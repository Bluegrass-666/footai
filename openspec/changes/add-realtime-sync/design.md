# Design

## Context

见 proposal.md 的 Why。影响本设计的事实：

- `services/realtime` 只有配置、日志、健康与优雅退出（`cmd/realtime/main.go`），没有 WebSocket、票据或派发代码。
- gateway 的会话存在 Postgres `app.watch_sessions`；没有认证中间件，访客会话由服务端生成主体，私有路由只校验 `X-Watch-Session`。
- 仓库没有任何事件总线：无 Postgres `NOTIFY`、无 Redis pub/sub、无 outbox；facts 不发事件，director 只写结构化日志，companion 的 broker 是进程内的 SSE（`services/companion/internal/httpapi/api.go:455`）。
- Redis 只有 realtime 的一条 TCP 健康检查；没有任何 Redis 客户端依赖。
- 契约 1.18.0，OpenAPI 中没有 realtime 路径；客户端为 Flutter，`SnapshotStore` 每 5 秒轮询（`apps/companion_client/lib/match_room/snapshot_store.dart:175`）。
- 9 个 `FEATURE_*` 默认 false，非布尔值拒绝启动。

## Goals / Non-Goals

**Goals:**

- 用一次性票据建立会话范围内的连接，先给快照基线，再给按订阅递增的增量。
- 重复、乱序、跳号、断线、结束与取消都收敛到可解释的状态，而不是猜测。
- 客户端在实时不可用时保持今天的轮询与文字能力。
- 默认关闭，可一键回退到轮询。

**Non-Goals:**

- 事件总线、outbox、跨进程 pub/sub；本轮用 watcher 桥接。
- 身份认证与长期凭据；票据只绑定会话与主题。
- 可丢弃呈现类动作的实时投递（舞台动作仍走 director 现有路径）。
- 多实例水平扩展、Prometheus/OTel、亚秒级延迟。

## Decisions

### 1. 票据由 gateway 签发，Redis 存储，realtime 消费

gateway 新增 `POST /v1/realtime/tickets`：校验会话存在且未结束/删除、计算允许主题、限速，然后以 `SET NX PX 60000` 写入 `rt:ticket:<id>`，值只含会话、主题、摘要与过期时间。realtime 用 `GETDEL` 消费，原文不写日志。

替代方案：realtime 自己签发（把会话与权限判断放进了不该做业务判定的模块）；Postgres 表（给一次性凭据留下可查询历史）。

### 2. 单进程、两个内部包

`services/realtime` 内新增 `internal/conn`（握手、订阅、发送）与 `internal/dispatch`（watcher、序号、交付门）。不拆 `cmd/gateway` 与 `cmd/dispatcher`，保持一个进程、一个端口 8083、一次优雅退出。

### 3. 事件来源：会话级 watcher，每秒读 gateway 并扇出

每个有订阅的会话起一个 watcher，每秒读取 `GET /v1/watch-sessions/{id}`（控制版本、状态）与 `/snapshot`（事实版本、比分、状态、安全开关）。仅在版本变化时生成信封，向该会话的所有订阅扇出。订阅清零后 watcher 停止。

这是桥接方案：延迟下限 1 秒，验收按“秒级收敛”。替代方案 `NOTIFY`/outbox 需要改 facts、director 的写入路径；Redis pub/sub 需要给多个服务新增发布者；HTTP 回调把顺序与重试问题转嫁给上游。

### 4. 主题保持 55 号的四类子主题

每个会话允许 `watch_session.snapshot_changed`、`watch_session.control_changed`、`watch_session.correction`、`voice_turn.capture_changed`。订阅逐主题授权；“缩窄”可以只停某些主题而不断开连接。

### 5. 快照基线在 subscribe 之后，序号从 1 开始

`subscribe` 成功后发送 `snapshot`（取 gateway 当前快照），客户端 `snapshot_ack` 后 watcher 才开始下发增量；每个订阅的 `sequence` 从 1 递增，只在订阅内有效。

55 号把“续接游标”写在 HTTP 快照响应里；本设计不在 HTTP 快照返回游标，因为游标是订阅级、订阅尚未建立时不存在。偏差记在下方。

### 6. 确认、去重与跳号

客户端维护已处理 `message_id` 的短期集合与最高连续序号；`ack` 只带订阅、最高连续序号与已见版本。状态关键与任务关键消息必须确认；可丢弃呈现不重发。序号跳号、版本倒退、同序号内容冲突分别进入重取、丢弃、中止订阅。

### 7. 续接三态，游标纯内存

`resume` 携带会话、订阅、最后序号、最后快照版本与控制版本；服务返回 `resume_ok` / `snapshot_required` / `session_closed`。游标不落 Redis，进程重启即全部失效，客户端回到快照。

### 8. 交付门按控制版本与取消矩阵执行

每次交付前比对当前控制版本；不一致返回 `DELIVERY_CANCELLED`。静音、严格保护、结束、删除、事实撤回、风险收缩按 55 号 §6.2 取消对应动作，不降级为更轻的关系话术。

### 9. 客户端与轮询互斥

订阅成功后暂停 `SnapshotStore` 轮询；连接失败或关闭立即恢复轮询并 `refresh()`。退避 1/2/4/8/16 秒，带 ±20% 抖动，连续 6 次失败停止自动重连，显示手动重试。后台恢复先读会话与快照，麦克风与自动声音保持关闭。

### 10. 开关默认关闭

新增 `FEATURE_REALTIME`，未设置视为 false。关闭时票据路由返回 404、握手不可用，客户端行为与今天一致；打开后在本地开发与场景中使用。

### 11. 合同布局

OpenAPI 升 1.19.0，只加票据路径与响应结构；新增 `packages/contracts/realtime/` 的 `envelope.schema.json`、`control.schema.json` 与 `README.md`。`check-contracts.ps1` 断言信封必填字段、控制消息类型与契约版本；`events/events.md` 不新增条目，因为实时消息不是领域事件。

握手票据优先用 `X-Realtime-Ticket` 头；Flutter 的 Web 目标无法附加自定义握手头，因此服务端同时接受 `?ticket=` 查询参数。票据 60 秒、单次使用、只绑定会话，不接受长期凭据。

### 12. 观测只记元数据

`/v1/realtime/health` 返回连接结果、票据类别、重连结果、快照恢复次数、跳号收敛率、取消生效率、版本不匹配计数与资源水位；`slog` 只记标识摘要、主题类别、序号跨度与错误类别，不记消息正文、转写、音频或完整 IP。

### 13. 错误映射

| 错误 | 用户语言 | 客户端动作 |
|---|---|---|
| `TICKET_EXPIRED` | 实时连接需要重新建立。 | 申请一次新票据或改用快照 |
| `TOPIC_NOT_ALLOWED` | 当前会话无法使用这项实时内容。 | 停止订阅，不枚举其它主题 |
| `RESUME_SNAPSHOT_REQUIRED` | 正在同步当前状态。 | 清空局部队列并取快照 |
| `SESSION_ENDED` | 本场已结束。 | 清理并停止重连 |
| `CONTROL_VERSION_STALE` | 设置已更新到较新状态。 | 取快照，允许用户再选择 |
| `DELIVERY_CANCELLED` | 不必主动打扰。 | 丢弃本地动作 |
| `RATE_LIMITED` | 操作过于频繁，请稍后再试。 | 退避，保留文字与结束 |
| `PROTOCOL_INVALID` | 实时更新暂不可用。 | 关闭订阅，进入快照模式 |

## 与 55 号的偏差

| 文档假设 | 本仓库现实 | 处置 |
|---|---|---|
| `apps/web` + `pnpm realtime:verify` | 只有 Flutter `apps/companion_client` | 接 Flutter，命令改为 `flutter test` 与场景脚本 |
| `services/realtime/cmd/gateway` 与 `cmd/dispatcher` 两进程 | 单服务固定端口 8083、统一优雅退出 | 单进程两个内部包 |
| 上游已有事件可消费 | 没有任何事件总线 | watcher 桥接，延迟按 1 秒验收 |
| HTTP 快照返回续接游标 | 游标是订阅级，订阅前不存在 | 快照只返回版本，游标在订阅内 |
| 申请票据的请求已认证 | 访客会话无认证，只校验会话标识 | 票据绑定会话与主题，待身份切片收紧 |

## Risks / Trade-offs

- **1 秒 watcher 的负载**：每会话每秒两次读 gateway；订阅清零即停止，健康摘要暴露 watcher 数量与轮询耗时。多实例扩展不在本轮。
- **无认证**：持有会话标识即可申请票据；由 60 秒 TTL、主题白名单与限速约束，身份切片后再收紧。
- **进程重启**：所有游标失效，客户端重取快照；这是刻意选择，避免把连接状态持久化成用户痕迹。
- **实时与轮询双写**：客户端必须在订阅成功后暂停轮询，否则同一条比分可能渲染两次；场景与单元测试都要覆盖。
- **新依赖**：`coder/websocket v1.8.15`、`redis/go-redis/v9 v9.24.1`（gateway 与 realtime）、Flutter `web_socket_channel 3.0.3`。许可证随依赖登记，升级走新的决策记录。

## Migration Plan

1. 无数据库迁移；Redis 新增 `rt:ticket:*` 命名空间，TTL 60 秒，不持久化。
2. 先合入合同与开关（默认 false），部署后行为不变。
3. 打开 `FEATURE_REALTIME` 后按 P1–P4 逐阶段放行。
4. 回退：关闭开关并重启 realtime；客户端自动回落轮询，已建立连接在下一次校验时关闭。

## Open Questions

- 单实例连接上限与 watcher 批量读取的容量数字，留到 P4 用压测确定，不阻塞前三个阶段。

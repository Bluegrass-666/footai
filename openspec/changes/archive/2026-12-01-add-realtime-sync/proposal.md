# Proposal

## Why

客户端目前每 5 秒轮询一次快照（`apps/companion_client/lib/match_room/snapshot_store.dart:175`），事实、控制与结束都以轮询边界收敛；断线后只能等下一次轮询，语音与舞台的迟到动作没有跨进程的取消通道。55 号要求先给当前状态、再给变化，并让取消与结束优先于送达。仓库里没有事件总线、没有实时连接，这是补齐这条用户承诺的最小切片。

## What Changes

- 新增短期、一次性、绑定会话与主题白名单的票据，以及基于票据的 WebSocket 握手。
- 连接后先取快照基线，确认后再接收按订阅递增的增量信封。
- 状态关键与任务关键消息需要应用层确认；重复消息不重复呈现；跳号立即重取快照。
- 断线续接三选一：`resume_ok`、`snapshot_required`、`session_closed`；恢复时先快照，不重开麦、不续播旧声音。
- 交付前核验控制版本；静音、严格保护、结束、删除、撤回与风险变化取消未送达动作。
- 服务端以会话级 watcher 每秒读取 gateway 会话与快照并扇出，作为事件总线出现前的桥接方案。
- 客户端在订阅期间暂停轮询，断线立即恢复轮询；新增 `FEATURE_REALTIME`，默认 `false`。
- 契约升 1.19.0：OpenAPI 增加票据路径，新增 `packages/contracts/realtime/` 存放信封与控制消息 schema。

## Capabilities

### New Capabilities

- `realtime-connection`: 票据签发与消费、WebSocket 握手、主题逐项授权、连接状态与关闭、错误语义、开关关闭时的路由不存在。
- `realtime-delivery`: 快照基线、统一信封与订阅序号、应用层确认、去重与跳号收敛、续接三态、交付门与取消矩阵、最小观测。

### Modified Capabilities

- `snapshot-sync`: 实时增量必须复用同一套快照版本规则，跳号仍回到重取，而不是新增一套实时版本判定。
- `client-degradation`: 实时通道不可用时必须回落到现有 D0–D3 与轮询路径，保留最后确认状态、文字与控制入口。

## Impact

- `services/realtime`：新增票据消费、连接网关、会话 watcher、派发与健康摘要；新增依赖 `coder/websocket`、`redis/go-redis/v9`。
- `services/gateway`：新增 `POST /v1/realtime/tickets` 与 Redis 票据写入；新增 `redis/go-redis/v9`。
- `packages/contracts`：OpenAPI 1.19.0；新增 `realtime/` 的 `envelope.schema.json`、`control.schema.json` 与说明；`check-contracts.ps1` 增加断言。
- `packages/gokit`：配置新增 `FEATURE_REALTIME`，未设置视为 `false`。
- `apps/companion_client`：新增实时客户端与连接状态；订阅期间暂停轮询，失败回落。
- `scripts`：新增 `scenario-rt1..rt4.ps1` 与 `acceptance.ps1` 的 `RT1..RT4` 阶段。
- `operations/runbooks`、`docs/acceptance`、`docs/handover`：实时通道运行与交接记录。
- 数据库无迁移；Redis 只存票据，键带 TTL，不持久化消息或游标。

# Tasks

## 1. P1 票据与范围（RT1）

- [x] 1.1 合同：OpenAPI 升 1.19.0，新增 `POST /v1/realtime/tickets` 与票据响应；新建 `packages/contracts/realtime/envelope.schema.json`、`control.schema.json`、`README.md`；`check-contracts.ps1` 断言信封必填字段与控制消息类型，验证：`pwsh scripts/check-contracts.ps1` 通过
- [x] 1.2 开关：`packages/gokit/config` 新增 `FEATURE_REALTIME`，未设置视为 false，非布尔拒绝启动；`.env.example` 补一行 false，验证：`go test ./packages/gokit/...` 与 `check-defaults.ps1` 通过
- [x] 1.3 gateway 票据路由：`POST /v1/realtime/tickets` 校验会话存在且有效、结束/删除返回 409/410、按会话限速，写 Redis `rt:ticket:<id>`（`SET NX PX 60000`，只存摘要与主题），验证：有效会话返回票据；结束会话被拒；重复申请受限；日志不含票据原文
- [x] 1.4 realtime 握手：`GET /v1/connect` 升级 WebSocket，`GETDEL` 消费票据，返回 `connection_ready`；未知/过期/重放票据拒绝；`FEATURE_REALTIME` 关闭时票据路由与握手均不存在，验证：手工连接与 `scenario-rt1` 覆盖
- [x] 1.5 订阅授权与基线：`subscribe` 逐主题校验白名单与会话范围，越权返回 `TOPIC_NOT_ALLOWED`；本会话主题返回一次当前快照，验证：V2 与其它会话主题被拒
- [x] 1.6 Flutter 最小客户端：申请票据、建立连接、显示“已连接 / 快照模式”、失败回落轮询；订阅期间暂停 `SnapshotStore`，验证：`flutter test` 覆盖连接状态与回落，`flutter analyze` 无新问题
- [x] 1.7 术语：在 `CONTEXT.md` 补 `缩窄`、`本场暂停`、`关闭` 三条，验证：三处用词与 design 第 4 条一致
- [x] 1.8 场景与门禁：新增 `scenario-rt1.ps1`（V1、V2、票据重放、开关关闭 404），`acceptance.ps1` 增加 `RT1`，验证：`pwsh scripts/acceptance.ps1 -Stage RT1 -ProductDocsRoot product/docs` 通过

## 2. P2 快照与序号（RT2）

- [x] 2.1 信封与序号：生成 `message_id`、`subscription_id`、订阅内 `sequence`、三套版本与 `expires_at`，验证：单元测试覆盖递增、单订阅隔离与过期字段
- [x] 2.2 会话 watcher：每个有订阅的会话每秒读 gateway 会话与快照，版本变化才扇出；订阅清零即停止，验证：单元测试用假来源断言读次数与停止条件
- [x] 2.3 基线流程：`subscribe` → `snapshot` → `snapshot_ack` → 增量；未确认不发增量，验证：V3 场景通过
- [x] 2.4 客户端去重与版本：已处理 `message_id` 集合、版本比较、跳号进“正在同步”并 `refresh()`，验证：`flutter test` 覆盖重复、旧版本、跳号三条
- [x] 2.5 重发与幂等：服务端可重发，客户端确认但不重复呈现；可丢弃呈现不补发，验证：V4 场景与单元测试
- [x] 2.6 场景与门禁：`scenario-rt2.ps1`（V3、V4、V5、V6），`acceptance.ps1` 增加 `RT2`，验证：`acceptance -Stage RT2` 通过

## 3. P3 续接与取消（RT3）

- [ ] 3.1 续接三态：`resume` 与 `resume_ok` / `snapshot_required` / `session_closed`；游标纯内存，重启即失效，验证：V8 通过；重启后返回 `snapshot_required`
- [ ] 3.2 客户端恢复：退避 1/2/4/8/16 秒带 ±20% 抖动，6 次后停止并显示手动重试；后台恢复先读会话与快照，语音与自动声音保持关闭，验证：`flutter test` 覆盖退避序列、上限与恢复文案
- [ ] 3.3 交付门：每次交付前比对控制版本，不一致返回 `DELIVERY_CANCELLED`；静音、严格保护、结束、删除、撤回、风险变化按取消矩阵取消未送达动作，验证：V7、V10、V12 通过
- [ ] 3.4 关闭语义：结束或删除时关闭订阅与连接，客户端不自动重连，验证：V11 通过
- [ ] 3.5 场景与门禁：`scenario-rt3.ps1`（V7–V12），`acceptance.ps1` 增加 `RT3`，验证：`acceptance -Stage RT3` 通过

## 4. P4 观测与降级（RT4）

- [ ] 4.1 健康摘要：`/v1/realtime/health` 返回连接结果、票据类别、重连结果、快照恢复次数、跳号收敛率、取消生效率与版本不匹配计数；`slog` 只记元数据，验证：场景断言字段存在且不含正文/转写/音频
- [ ] 4.2 限流：票据与订阅按会话限速，超限返回 `RATE_LIMITED`，验证：V14 通过，客户端退避且保留文字与结束
- [ ] 4.3 降级对齐：实时不可用映射到现有 `ClientLevel` D1/D2/D3，与 `client-degradation` 增量一致，验证：V15 与后台恢复场景，`flutter test` 覆盖级别转换
- [ ] 4.4 场景与门禁：`scenario-rt4.ps1`（V13、V14、V15、开关关闭回落），`acceptance.ps1` 增加 `RT4`，验证：`acceptance -Stage RT4` 通过
- [ ] 4.5 运行手册：新增 `operations/runbooks/realtime.md`（启停、开关、票据排障、Redis 键与 TTL、回退），验证：按手册可完成一次开启与关闭
- [ ] 4.6 交接：写 `docs/acceptance/RT*-20261201.md` 与 `docs/handover/RT.md`，区分已运行、未运行与未证明项，验证：报告与门禁输出一致

## 5. 收口

- [ ] 5.1 回归：`acceptance -Stage RT4` 与既有 `CP1`、`SP3` 各跑一次，确认回调与暂停路径未被实时改动破坏
- [ ] 5.2 归档：同步 4 份主规格并归档变更

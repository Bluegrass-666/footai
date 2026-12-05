# Tasks

## 1. 配置与合同

- [x] 1.1 在 `packages/gokit/config` 增加 `REPLAY_RESET_BEFORE_START`（未设置视为 `false`，非布尔拒绝启动）。验证：单测覆盖缺省、非法布尔、与 `REPLAY_ADMIN_ENABLED` 同时开启。
- [x] 1.2 在 `packages/contracts/openapi/openapi.yaml` 说明 `POST /v1/admin/replays` 的受控重置语义与 `503 reset_failed`，`info.version` 升到 `2.17.0`。验证：`pwsh scripts/check-contracts.ps1` 通过（含版本断言同步）。
- [x] 1.3 在 `packages/gokit/buildinfo` 与契约 README 登记 `2.17.0`。验证：`go test ./packages/gokit/...` 通过。

## 2. 存储层重置

- [x] 2.1 在 `services/facts/internal/store` 增加 `ResetMatchFacts(ctx, matchID)`：单事务删除该场的 `conflict_clusters`、`fact_ledger_entries`、`match_snapshots`，插入 `waiting` 快照（version 1、比分为空）。验证：单测覆盖删除范围、快照重建、其它场次不受影响、事务失败回滚。
- [x] 2.2 断言删除表名白名单固定、SQL 只按 `match_id` 过滤。验证：单测对 SQL 常量做字符串断言（禁止出现其它表名或无条件 DELETE）。

## 3. 运行器钩子

- [x] 3.1 运行器 `Start` 增加 `beforeStart func(context.Context) error`：占位成功后、goroutine 启动前执行；失败时释放槽位并返回可识别错误。验证：单测覆盖钩子成功后开跑、钩子失败后槽位释放、并发重复启动时钩子不被执行第二次。
- [x] 3.2 handler 在开关开启时传入重置钩子，失败映射为 `503 reset_failed`，且不启动回放。验证：HTTP 单测覆盖成功路径与失败路径（假 store 返回错误）。

## 4. 验收与回归

- [x] 4.1 跑 `go test ./packages/gokit/... ./services/facts/... ./services/gateway/...`。验证：全绿留档。
- [x] 4.2 staging 演练：开关开启后点播一场，确认账本被重置为 `waiting`、快照从 1 重新推进到终场；再次点播仍从头开始；运行中重复点击返回 409 且账本未被清空。验证：请求/响应与数据库状态记录。
- [x] 4.3 在 `operations/runbooks` 补充开关说明与「不得带入生产」的边界，并在 `docs/handover` 记录验收。验证：文档命令按原样可执行。

## Workflow follow-up

- 评审通过后归档本变更，并把 delta 合并回 `replay-control` 主规格。

# Tasks

## 1. 契约与来源登记

- [x] 1.1 在 `packages/contracts/openapi/openapi.yaml` 新增 `GET /v1/matches/{id}/timeline` 路径、查询参数与响应 schema（事件、待确认槽位、分页字段），`info.version` 升到 2.2.0；运行 `pwsh scripts/check-contracts.ps1` 确认通过。
- [x] 1.2 在 `packages/contracts/README.md` 版本表新增 2.2.0 行（纯增量），运行文本检查确认版本号与 openapi 一致。
- [x] 1.3 新增 `infrastructure/database/migrations/0027_replay_source.sql`，以 `ON CONFLICT DO NOTHING` 插入 `demo-replay`（`synthetic=true`、`tier=S3`、`state=active`、槽位白名单、覆盖 `demo-001`）；用迁移运行器连续执行两次确认幂等，并确认不改表结构。

## 2. 回放驱动

- [x] 2.1 新增 `services/facts/internal/replay` 的脚本解析与校验：只接受 `match_stage` / `goal_event` / `match_end` 与 `upsert` / `correct` / `retract`；单元测试覆盖白名单外槽位与动作被拒绝。
- [x] 2.2 实现稳定 `operation_id` 推导（`source_id + source_version + event_key/stage/result`）与按 `at_minute` 排序投递；单元测试覆盖重排与重复投递得到同一标识。
- [x] 2.3 新增 `services/facts/cmd/replay-stream`，支持 `-script`、`-speed`、`-dry-run`；dry-run 只校验与打印，不写库；运行一次 dry-run 确认输出与退出码。
- [x] 2.4 接入 `store.ApplyCandidates` 并覆盖中断恢复：同一 `source_version` 重跑返回 `unchanged`，不新增条目、不改快照版本；集成测试断言。
- [x] 2.5 新增 `scripts/replay-stream.ps1` 本地编排（参数透传、失败码透传），按 README 命令运行一次确认可用。

## 3. 时间线读端点

- [x] 3.1 新增 `services/facts/internal/store/timeline.go`：同一只读事务读取场次、最新快照、账本条目与 open 冲突簇；只选已确认/更正/撤回与待确认槽位名；单元测试断言响应不含候选载荷、来源凭据或账本条目原文。
- [x] 3.2 在 `services/facts/cmd/facts/main.go` 注册 `GET /v1/matches/{id}/timeline`，实现 `after_position`、`limit`（上限 200）与未知场次 404；handler 测试覆盖分页与 404。
- [x] 3.3 `score_after` 对进球事件复用 `ledger.Project` 计算前缀结果；测试覆盖多进球、更正与撤回，并断言与快照比分一致。
- [x] 3.4 运行 `pwsh scripts/check-contracts.ps1` 与 facts 包测试，确认路由与契约一致。

## 4. 场景验收

- [x] 4.1 编写合成回放脚本与用例（A1 进球、A3 更正/撤回、A4 重复投递、A5 乱序），自动化断言账本、快照与时间线结果；用例只含合成数据。
- [x] 4.2 覆盖 A2 冲突：注入互斥候选，断言建立冲突簇、时间线标确认中、比分不前进。
- [x] 4.3 覆盖 A9：未知场次 404；把 `demo-replay` 置 `stopped` 后写入被拒绝、时间线不变。
- [x] 4.4 端到端验证问答引用：在回放确认后读取 `companion-snapshot`，确认 `confirmed_slots` 含新事件与分钟；若运行本地 companion，提一个问题并断言回答中的事实声明落在已确认槽位。
- [x] 4.5 在 `docs/handover/` 记录变更摘要、文件清单、命令输出、未解决风险与回退步骤（停驱动、retract、来源置 stopped、代码回退）。

## Workflow follow-up

- 按项目评审要求审阅后归档 change。
- 归档后核对主 spec 中的 delta 已正确合并。

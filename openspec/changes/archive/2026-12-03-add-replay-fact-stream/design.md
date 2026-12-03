# Design

## Context

- 账本 `fact_ledger_entries` 只追加，`operation_id` 全局唯一，槽位白名单为 `match_stage` / `goal_event` / `match_end`（`0011_fact_ledger.sql`）。
- `store.ApplyCandidates` 已实现完整语义：来源必须 `tier=S3`、`state=active`；无冲突自动确认；互斥建冲突簇；`correct` / `retract` 只追加并指向原确认；每次写入后调用 `projectAndWrite` 更新快照。
- `cmd/ledger-apply` 已能读取候选 JSON 并调用 `ApplyCandidates`，但没有时间推进与回放脚本概念。
- 读侧已有 `store.ConfirmedSlots` / `PendingSlots` 与 `companion-snapshot`；`ledger.Project` 是唯一比分投影函数。
- `fact_sources` 已有 `synthetic` 列与 S0–S4 等级；现有 `source-registry` 场景与 S3 候选规则存在文字冲突，已在本次 delta 中收敛。
- `demo-001` 当前快照 v2、已确认 1:0；本变更不修改既有条目。

## Goals / Non-Goals

**Goals:**

- 一条可复现的合成事实流：脚本 → 按时推进 → 候选 → 既有确认/冲突/更正规则 → 快照。
- 一个只读时间线端点，复用账本与投影，不新增事实来源或第二套判定。
- 幂等、可中断恢复、可回退；不改任何既有端点语义。

**Non-Goals:**

- 客户端时间线 UI、实时推送、会话级防剧透过滤。
- 真实供应商、外部网络请求、卡牌/换人等新槽位。
- 改变自动确认、冲突或运营复核的既有语义。

## Decisions

### D1. 回放是 CLI 驱动，不是常驻服务

新增 `cmd/replay-stream`，按脚本推进并逐批调用 `store.ApplyCandidates`。不把调度塞进 facts 服务，也不新增 daemon 或定时轮询。

- 备选：在 facts 服务内加后台调度——被否，违反「服务不主动发起、FEATURE 默认关」的边界，且演示只需要一次性运行。
- 备选：外层脚本反复调用 `ledger-apply`——被否，无法保证节奏、幂等映射与中断恢复。

### D2. 脚本格式与操作标识

脚本为 JSON：`match_external_id`、`source_id`、`source_version`、`speed`、`events[]`；每条事件含 `at_minute`、`slot`、`action`（默认 `upsert`）、`payload`。

`operation_id` 由 `source_id + source_version + 事件稳定键` 组成；进球用 `event_key`，阶段用 `stage` 值，终场用 `result`。稳定键必须来自脚本内容，不用数组下标，避免重排后误判为新事件。

- 备选：用文件哈希 + 序号——被否，重排或插入会改变序号，破坏幂等。

### D3. 节奏与恢复

默认 1 个比赛分钟 = 1 秒墙钟，`-speed` 可调；`-dry-run` 只校验与打印不写库。进程中断后重新运行同一 `source_version`，已提交操作的 `operation_id` 命中，返回 `unchanged`，未提交事件继续。超出当前时间的脚本事件按 `at_minute` 顺序投递，不做追赶式批量写入。

### D3a. 阶段递进不交给回放驱动

既有账本把同一槽位的不同载荷视为互斥：`match_stage` 从 `first_half` 推进到 `half_time` 会建冲突簇而不是覆盖。这是共享事实语义，本次不改。因此回放脚本最多包含一个阶段值；比赛阶段推进仍由运营 `match-state` 负责，或等账本支持显式递进后另开合同。回放演示以进球为主。

### D4. 确认口径沿用非运营模式

驱动不设置 `OPERATOR_ROSTER_FILE`，保持现有「无冲突自动确认」。这是合成来源的演示口径，不是真实来源的准入决定；运营模式（只记候选、等待复核）留作可选环境变量，不在本变更实现。

### D5. 时间线读模型复用账本与投影

`GET /v1/matches/{id}/timeline` 在同一只读事务中读取：场次存在性、最新快照版本与位置、账本条目、open 冲突簇。事件从 `confirmed` / `corrected` / `retracted` 条目按位置生成；`pending` 只取冲突簇的槽位与原因。

- `score_after` 对每条进球事件调用既有 `ledger.Project` 计算前缀结果，不实现第二套比分规则；条目规模按 `limit` 绑定（≤200），演示规模下可接受。若后续条目增大，在 store 内改为单次折叠并加对比测试，属优化不改契约。
- 备选：不返回 `score_after`——被否，时间线需要显示比分关系才能满足 §5.4 的可读性。
- 备选：新建时间线表——被否，违反「账本唯一可解释来源」。

分页用 `after_position`（默认 0）与 `limit`（默认 50，上限 200）；未知场次 404。

### D6. 来源登记用幂等迁移

`0027_replay_source.sql` 以 `INSERT ... ON CONFLICT (source_id) DO NOTHING` 插入 `demo-replay`：`synthetic=true`、`tier=S3`、`state=active`、`license_scope='synthetic-demo-only'`、`allowed_data` 只含三个槽位、`coverage` 限定 `demo-001`、`review_due` 设为演示窗口后。同时补一条 `fact_source_refs` 映射（`demo-001` → `demo-001`），因为账本按外部映射解析场次；缺它回放在写入前失败。映射用 `NOT EXISTS` 保证幂等。不改表结构。

### D7. 契约与版本

openapi 新增路径与 schema，`info.version` 2.1.0 → 2.2.0；`packages/contracts/README.md` 版本表同步。响应只含公共事实字段，错误沿用既有错误信封。

## Risks / Trade-offs

- [时间线可能泄露候选] → 查询只取已确认/更正/撤回与冲突簇槽位名；集成测试断言响应不含 `payload`、`source_id`、`source_version`。
- [`score_after` 前缀投影成本] → `limit` 上限 200；条目增大后改为单次折叠，并加与 `ledger.Project` 的一致性测试。
- [自动确认口径被误用于真实来源] → 来源必须 `synthetic=true` 且脚本驱动；真实来源仍需独立准入与决策记录。
- [回放时钟与演示节奏不一致] → `-speed` 可调，脚本可重跑；账本不依赖墙钟，只依赖提交顺序。
- [中断后重复确认] → `operation_id` 幂等；恢复测试覆盖。
- [与 `source-registry` 旧场景冲突] → 本次 delta 修改该场景，归档时以新文本为准。

## Migration Plan

1. 合并契约与迁移；执行 `0027`（只插入来源行）。
2. 部署 facts 新二进制，端点即刻可读；旧客户端不受影响。
3. 演示前运行 `replay-stream`；失败只影响本次回放，不影响既有账本。
4. 回退：停止驱动；对新增事件追加 `retract`；`demo-replay` 置 `stopped`；代码回退删除命令与端点。无破坏性迁移，无需数据修复。

## Open Questions

- 客户端时间线 UI 的排期与交互（另立合同）。
- 真实供应商的等级、许可与映射（另立决策记录）。

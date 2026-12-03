# Design

## Context

- 账本槽位白名单在 `0011_fact_ledger.sql`：`match_stage / goal_event / match_end`；`conflict_clusters` 同。
- `findConflict` 对进球按 `event_key + 不同队伍` 判冲突，对其它槽位一律「载荷不同即互斥」——新增可累加事件不能沿用该分支。
- `ConfirmedSlots` 用 `distinct on (slot)` 取每槽位最近一条，无法表达整场多张牌/多次换人。
- 时间线 `collapseEvents` 只识别三类槽位；客户端 `kindLabel` 只映射 goal/stage/end，未知统一显示「事件」。
- companion 的 `factGate` 只检查声明槽位是否在快照白名单内，粒度是槽位，不是具体事件。
- 迁移模式：`0025` 起要求八项元数据头与登记行；改约束需可重复执行。

## Goals / Non-Goals

**Goals**

- 六类事实槽位：可累加事件与状态槽位分开处理，非进球不改比分。
- 同 `event_key` 幂等、同键矛盾进冲突；两张牌并存。
- companion 能拿到有界事件列表，回答「谁被换下/谁吃牌」。
- 时间线与客户端能显示类型与最小详情；旧客户端不崩。

**Non-Goals**

- 首发阵容、伤情、球员照片/个人资料、真实供应商。
- 独立「争议」事件类型；争议只用状态表达。
- 逐事件比分、比分预测、自动判罚解释。

## Decisions

### D1. 槽位分两类：可累加事件与状态槽位

可累加：`goal_event`、`card_event`、`substitution`、`referee_decision`；状态：`match_stage`、`match_end`。

`findConflict` 对可累加槽位只在「同 `event_key` 且内容矛盾」时建簇，其余并存；状态槽位保留现行互斥。备选「所有槽位都可累加」被否：阶段推进会被错误地变成多条并存状态。

### D2. event_key 是事件身份，operation_id 仍是写入幂等键

事件身份用 `event_key`；回放的 `operation_id` 继续由 `source_id + source_version + action + 稳定键` 组成，稳定键对新增槽位同样取 `event_key`。备选「用分钟+类型做身份」被否：同分钟可能有两张牌或两次换人。

### D3. 载荷最小化并强校验

- `card_event`: `team`、`minute`、`player`、`card`（`yellow / second_yellow / red`）、`event_key`
- `substitution`: `team`、`minute`、`player_in`、`player_out`、`event_key`
- `referee_decision`: `team`（可空）、`minute`、`decision`（`penalty_awarded / penalty_retracted / var_review`）、`event_key`

未知枚举、越界分钟、空 `event_key` 一律拒绝并记录原因。`penalty_awarded` 与 `penalty_retracted` 是两条独立事件，不互相抵消；如需撤销用 `retract`。

### D4. 迁移只改 CHECK 约束

`0028_event_slots.sql` 先 `ALTER TABLE ... DROP CONSTRAINT`（若存在）再 `ADD CONSTRAINT`，把槽位白名单扩为六类；`conflict_clusters` 同步。不改列、不重写数据；已登记条目不受影响。回退需另立迁移收窄约束，且必须确认没有新增槽位数据。

### D5. companion 使用有界 recent_events

快照新增 `recent_events`：只含 `confirmed` 与 `corrected`，按分钟倒序，最多 20 条；`retracted` 不进入（不得被引用），待确认仍只在 `pending_slots`。备选「返回全部事件」被否：上下文不可控且浪费 token。

提示词要求只引用列表中的事件；`factGate` 允许六类槽位声明，待确认槽位继续拦截。已知限制：门禁是槽位级而不是事件级，模型可能在同一槽位内编造细节——靠提示词与后续事件级门禁收敛，本次记录为风险。

### D6. 时间线与客户端共用 kind/detail

时间线为新增槽位返回 `kind` 与可选 `detail`（`card`、`player`、`player_in`、`player_out`、`decision`）。详情来自已确认载荷，不含来源或候选。客户端 `kindLabel` 增加映射；未知 kind 仍显示「事件」。

### D7. 契约 2.3.0 纯增量

数值字段与既有字段不变，只新增事件类型、`detail` 与 `recent_events`；旧客户端忽略新字段。`buildinfo`、`check-contracts.ps1`、`contracts/README.md` 同步。

## Risks / Trade-offs

- [裁判判罚属高影响事实，误报代价高] → 合成来源自动确认只用于演示；真实来源仍需准入与复核；冲突保持等待。
- [槽位级门禁放行同槽位编造] → 提示词约束 + 任务记录；事件级门禁另立合同。
- [recent_events 截断导致早期事件不可问] → 20 条覆盖单场常见事件；超出时角色必须说明只覆盖最近事件。
- [CHECK 约束变更影响既有库] → 只放宽枚举，不重写行；迁移连续执行两遍验证。
- [旧客户端不识别 detail] → 纯增量字段，未知字段被忽略；未知 kind 中性降级。

## Migration Plan

1. 契约与迁移先行；执行 `0028`（只放宽 CHECK），连续两遍验证。
2. 部署 facts 与 companion；时间线与快照新增字段即刻可读，旧客户端不受影响。
3. 回放新增事件；失败只影响本次回放，不改既有条目。
4. 回退：停回放；对新事件追加 `retract`；代码回退；约束收窄需另立迁移并确认无新增槽位数据。

## Open Questions

- 事件级事实门禁（按 `event_key` 校验声明）是否单独立项。
- 真实来源的判罚确认门槛与复核角色。

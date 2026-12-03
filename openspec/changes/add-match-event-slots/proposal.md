# Proposal

## Why

客户端时间线已上线，但事实域只有进球、阶段、终场三类事件，观众看不到红黄牌、换人与裁判判罚。用户明确要求颗粒度到人员变动、裁判判罚与球场争议；`47 §2.3` 也把红黄牌/关键判罚列为首轮优先槽位。没有这些事件，「场上发生了什么」只能回答进球，无法支撑最终形态。

## What Changes

- 新增事件类型：`card_event`（黄/两黄/红）、`substitution`（上/下场球员）、`referee_decision`（点球判给/撤销、VAR 复核）。
- 账本区分**可累加事件**与**状态槽位**：新事件按 `event_key` 去重，同键矛盾才建冲突簇；`match_stage` / `match_end` 的互斥语义不变。
- 非进球事件不改比分；更正/撤回只追加条目。
- `companion-snapshot` 增加有界 `recent_events`（最近 20 条，按分钟倒序），提示词与事实门禁允许引用这些事件，且待确认事件不得被说成结论。
- 时间线 `kind` 增加 `card / substitution / decision` 与可选 `detail`（牌色、上/下场球员、判罚类型）。
- 回放脚本白名单扩展三类事件；契约 2.2.0 → 2.3.0（纯增量）；迁移 `0028` 只改槽位 CHECK。
- **不包含**：首发阵容、伤情、球员照片或个人资料、真实供应商、「争议」事件类型（只用状态表达）。

## Capabilities

### New Capabilities

- `match-events`: 比赛事件的类型、最小载荷、可累加身份（`event_key`）与状态语义；供账本、投影、时间线与问答共同引用。

### Modified Capabilities

- `fact-ledger`: 槽位白名单扩展为六类；新增可累加事件的去重与冲突规则，状态槽位语义不变。
- `fact-projection`: 运行时快照从三槽位扩展为六类事件，并增加有界 `recent_events`；待确认仍只给槽位名与原因。
- `fact-timeline`: 事件类型增加 `card / substitution / decision` 与可选详情字段。
- `fact-stream-ingestion`: 回放脚本白名单增加三类新事件，稳定键与幂等规则沿用。

## Impact

- **契约**：`packages/contracts/openapi/openapi.yaml` 的 timeline 与 companion-snapshot schema；`info.version` 2.3.0。
- **facts**：`internal/ledger`（槽位/载荷/校验）、`internal/store`（可累加冲突与去重、`recent_events`、timeline kind/detail）、`cmd/facts`（响应）、`internal/replay` 与 `cmd/replay-stream`（白名单）。
- **数据**：迁移 `0028_event_slots.sql` 扩展 `fact_ledger_entries` 与 `conflict_clusters` 的槽位 CHECK；不改表结构、不新增用户数据类别。
- **companion**：`factsclient` 读取 `recent_events`；`llm` 提示词与 `gate` 允许引用已确认事件，待确认仍阻断。
- **客户端**：`match_room/timeline_models.dart` 增加类型文案与详情展示；未知 kind 仍中性降级。
- **不受影响**：比分规则、阶段推进、`director`、`voice`、`tts`、`gateway`、`privacy`、删除路径。
- **风险**：裁判判罚属高影响事实，合成来源自动确认只用于演示；真实来源仍需准入与复核。若产品要求「争议」成为独立类型，与本次「只用状态表达」的默认冲突，需另行决策。

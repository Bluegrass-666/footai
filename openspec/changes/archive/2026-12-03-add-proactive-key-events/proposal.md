# Proposal

## Why

现有的主动提醒只覆盖进球。用户希望它也能覆盖红牌、点球/VAR 等关键判罚，以及「已经推送过的事件被更正/撤回」这种最需要解释的变化。只推进球会让主动回应在演示里显得单薄，也让更正承诺只停留在时间线里。

## What Changes

- 触发面扩展：进球、红牌、点球判给/撤销、VAR 改判，以及**本会话已推送过的事件**的更正/撤回。
- 新增分类授权 `proactive_kinds`（`goal / key_decision / correction`，默认 `["goal"]`），与 `allow_proactive` 总开关取「与」。
- facts `companion-snapshot` 增加有界 `recent_changes`（含 confirmed/corrected/retracted、`event_key`、kind、detail），供事件级 diff 与更正链路使用。
- `delivery_actions` 增加 `event_key`；同一事件 + 状态只投一次；更正只对已送达事件生成，文案含「此前那条」。
- 配额从 2 条提高到 3 条，优先级：进球 > 红牌/点球 > 更正；黄牌/换人默认不推。
- 契约 2.7.0（纯增量）；迁移 `0031`。

## Capabilities

### New Capabilities

无。

### Modified Capabilities

- `proactive-alert`: 触发面从进球扩展到关键判罚与更正；新增分类授权、优先级与更正链路。
- `fact-projection`: 运行时快照增加有界 `recent_changes`，使导演台能做事件级 diff 与更正提醒。

## Impact

- **契约**：controls 增加 `proactive_kinds`；companion-snapshot 增加 `recent_changes`；DeliveryAction 增加 `event_key`。
- **数据**：迁移 `0031` 给会话控制加 `proactive_kinds` JSONB（默认 `["goal"]`），投递动作加 `event_key` 可空列。
- **facts**：快照查询增加变更列表（含撤回），有界 20 条。
- **director**：事件级 diff、分类与优先级、更正链路、模板登记、配额。
- **客户端**：分类多选、展示、急停。
- **不受影响**：事实确认规则、eligibility 的防剧透语义、声音与舞台强动作。
- **风险**：提醒面扩大后打断频率上升；用分类授权、默认只开进球、配额与优先级收敛。更正链路依赖投递表记录，重启后仍可判断。

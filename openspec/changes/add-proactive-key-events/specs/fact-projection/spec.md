# Spec Delta

## ADDED Requirements

### Requirement: 运行时快照 MUST 提供有界变更列表

面向陪看运行时的快照 MUST 增加有界 `recent_changes`（最多 20 条），包含已确认、已更正与已撤回事件的 `event_key`、`slot`、`kind`、`status`、比赛分钟、队伍、最小详情与账本位置。变更列表 MUST NOT 包含候选载荷、来源细节或倾向性描述；MUST NOT 因请求方要求返回历史版本。

#### Scenario: 更正与撤回可见

- **WHEN** 某进球先确认后被更正，或某事件被撤回
- **THEN** `recent_changes` 中该 `event_key` 的状态为 corrected 或 retracted，详情仍可读

#### Scenario: 有界

- **WHEN** 变更超过 20 条
- **THEN** 只返回最近 20 条，按账本位置倒序

#### Scenario: 不含候选

- **WHEN** 某槽位存在冲突或待确认
- **THEN** 变更列表不出现该候选，只保留在待确认列表

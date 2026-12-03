# Spec Delta

## MODIFIED Requirements

### Requirement: 事实槽位 MUST 受白名单约束

本轮只接受 `match_stage`、`goal_event`、`match_end`、`card_event`、`substitution`、`referee_decision`；MUST NOT 提供可写的 `score` 槽位。载荷 MUST 按槽位校验；未知槽位 MUST 被拒绝。

#### Scenario: 非法槽位

- **WHEN** 候选使用白名单外的槽位
- **THEN** 追加拒绝条目并返回可解释原因，不进入确认

## ADDED Requirements

### Requirement: 可累加事件 MUST 按键去重且不互相冲突

`goal_event`、`card_event`、`substitution`、`referee_decision` 是可累加槽位：不同 `event_key` MUST 并存；同一 `event_key` 内容一致 MUST 不重复追加确认；同一 `event_key` 内容矛盾 MUST 建冲突簇。`match_stage` 与 `match_end` 仍是状态槽位，载荷不同即互斥的既有语义不变。

#### Scenario: 两张牌并存

- **WHEN** 同队两名球员先后得到黄牌
- **THEN** 两条确认条目并存，不建冲突簇

#### Scenario: 同键重复

- **WHEN** 同一 `event_key` 的换人候选再次到达
- **THEN** 返回不变结果，不追加第二条确认

#### Scenario: 同键矛盾

- **WHEN** 同一 `event_key` 的判罚候选在两份来源中结论不同
- **THEN** 建冲突簇，保持等待，不自动确认

# Spec Delta

## ADDED Requirements

### Requirement: 时间线 MUST 区分新事件类型并给出最小详情

时间线 MUST 为 `card_event`、`substitution`、`referee_decision` 返回 `kind`（`card / substitution / decision`）与最小 `detail`：牌色、上场/下场球员、判罚类型。`detail` MUST 只含公开比赛事实；未知类型 MUST 中性返回，MUST NOT 猜测语义或补造字段。已撤回与已更正事件 MUST 保留可读状态。

#### Scenario: 黄牌

- **WHEN** 读取一条已确认黄牌
- **THEN** 返回 `kind=card`、牌色与球员名，状态为已确认

#### Scenario: 换人

- **WHEN** 读取一条已确认换人
- **THEN** 返回 `kind=substitution` 与上场/下场球员名

#### Scenario: 判罚

- **WHEN** 读取一条已确认点球判罚
- **THEN** 返回 `kind=decision` 与判罚类型；比分不变

#### Scenario: 已撤回的牌

- **WHEN** 一张已确认黄牌被撤回
- **THEN** 事件状态为已撤回，历史记录保留，详情仍可读

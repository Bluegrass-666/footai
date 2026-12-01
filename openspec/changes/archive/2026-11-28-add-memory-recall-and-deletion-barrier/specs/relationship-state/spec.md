# Spec Delta

## MODIFIED Requirements

### Requirement: 关系状态 MUST 由生效许可派生且不落库

关系状态 MUST 取 `initial`、`calibrated`、`shared_watching` 之一，由生效许可与未到期记忆实时计算得出；许可生效但对应对象已暂停、已删除或已到期时，该项 MUST NOT 计入能力集。系统 MUST NOT 存储等级、分数、亲密度或任何可排序的数值；状态响应 MUST NOT 含状态 id、历史或推荐值。

#### Scenario: 无许可

- **WHEN** 主体没有任何生效许可
- **THEN** `GET /v1/relationship-state` 返回 `initial` 且能力集为空

#### Scenario: 一张表达许可

- **WHEN** 用户保存一项表达许可且未到期
- **THEN** 状态为 `calibrated`，能力集恰好多出该项

#### Scenario: 一张观赛许可

- **WHEN** 用户在表达许可之外保存一项观赛许可（如主队）
- **THEN** 状态为 `shared_watching`，能力集包含两类对象

#### Scenario: 撤回后自动下降

- **WHEN** 用户撤回观赛许可
- **THEN** 状态立即回到 `calibrated`，能力集不再包含观赛项，本回合不再使用该偏好

#### Scenario: 有卡但对象已删除

- **WHEN** 观赛许可仍在有效期内，但对应对象已被删除
- **THEN** 该项不计入能力集；若再无其它观赛对象，状态不超过 `calibrated`

#### Scenario: 有卡但对象已暂停

- **WHEN** 一项表达许可有效，而对应对象被用户暂停
- **THEN** 该项不计入能力集，恢复对象后重新计入

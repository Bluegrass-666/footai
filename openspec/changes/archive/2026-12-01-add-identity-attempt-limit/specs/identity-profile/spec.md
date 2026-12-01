# Spec Delta

## ADDED Requirements

### Requirement: 身份确认 MUST 限制失败尝试并在作废后冷却

每次身份确认挑战 MUST 最多接受 5 次失败提交；第 5 次失败时挑战 MUST 立即作废（`used_at` 置位）。自此刻起同一会话 MUST 在 15 分钟内拒绝发起新挑战与任何确认提交，返回 `429 too_many_attempts` 并带 `Retry-After`，且 MUST NOT 比较码值。冷却期满后原挑战仍不可用，正确码 MUST 返回 `400 invalid_code`；新挑战可以重新发起。成功确认 MUST 清零该会话的失败记录。冷却期间 MUST 保持访客本场、文字、控制与结束可用，MUST NOT 追加资料收集或使用角色化挽留。

#### Scenario: 第 5 次失败作废

- **WHEN** 同一挑战连续收到 5 次错误确认码
- **THEN** 该挑战作废；冷却期满后再提交原正确码返回 `400 invalid_code`

#### Scenario: 冷却期确认被拒

- **WHEN** 挑战作废后的冷却期内提交正确码
- **THEN** 返回 `429 too_many_attempts` 与 `Retry-After`，不比较码值

#### Scenario: 冷却期拒绝发起

- **WHEN** 挑战作废后 15 分钟内请求新的身份确认
- **THEN** 返回 `429 too_many_attempts` 与 `Retry-After`，不创建挑战

#### Scenario: 冷却期满恢复

- **WHEN** 自挑战作废起满 15 分钟
- **THEN** 允许发起新挑战；成功确认后该会话失败记录清零

#### Scenario: 失败不影响本场

- **WHEN** 用户处于失败或冷却状态
- **THEN** 快照、控制、仅文字与结束仍可用，响应不含额外资料或挽留文案

# Spec Delta

## ADDED Requirements

### Requirement: 恢复开始 MUST 限制失败尝试并冷却

同一会话连续 5 次失败的恢复码提交后 MUST 锁定 15 分钟；锁定期间任何恢复开始请求 MUST 返回 `429 too_many_attempts` 与 `Retry-After`，MUST NOT 再校验码值。成功开始 MUST 清零失败记录。失败或锁定响应 MUST NOT 预览显示名、主体标识或任何资料；会话 MUST 保持访客并可继续本场、结束与退出。计数 MUST 只保存范围、次数与时间戳，MUST NOT 保存提交的恢复码。

#### Scenario: 连续 5 次失败锁定

- **WHEN** 同一会话连续提交 5 次错误恢复码
- **THEN** 之后 15 分钟内的恢复开始返回 `429 too_many_attempts`，即使提交正确码

#### Scenario: 锁定响应不预览

- **WHEN** 处于失败或锁定状态
- **THEN** 响应只含 `code`、`message` 与 `request_id`，不含显示名或主体标识，会话仍为访客

#### Scenario: 冷却期满

- **WHEN** 锁定满 15 分钟
- **THEN** 允许再次提交；错误码仍返回 `400 invalid_recovery_code`

#### Scenario: 成功清零

- **WHEN** 正确的恢复码创建挑战
- **THEN** 失败记录清零，响应仍不含显示名与主体标识

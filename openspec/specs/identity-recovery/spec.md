# identity-recovery Specification

## Purpose

定义新设备恢复的安全边界：恢复码一次性、确认前不预览、确认后才共享资料，失败时保持访客最小模式。

## Requirements

### Requirement: 恢复码 MUST 只能在个人设备生成

恢复码 MUST 由已验证主体在个人显示下生成；码 MUST 只存哈希、一次性使用、10 分钟内有效；恢复能力 MUST 默认关闭。

#### Scenario: 访客生成恢复码

- **WHEN** 访客或共享显示请求生成恢复码
- **THEN** 返回 403 或 404，不生成码

#### Scenario: 码一次性

- **WHEN** 同一恢复码被使用两次
- **THEN** 第二次返回 `400 invalid_recovery_code`

### Requirement: 恢复开始 MUST NOT 预览私人资料

新设备 MUST 先作为访客；start MUST 只返回挑战标识与期限，MUST NOT 返回显示名、主体标识或任何资料。错误码 MUST 返回 `400 invalid_recovery_code`，会话 MUST 保持访客。

#### Scenario: 错误恢复码

- **WHEN** 新设备提交错误恢复码
- **THEN** 返回 400，响应不含显示名，`/subjects/me` 仍为 403 identity_required

#### Scenario: 确认前

- **WHEN** 正确恢复码创建挑战
- **THEN** start 响应不含显示名与主体 id

### Requirement: 确认后 MUST 挂接同一主体并共享资料

确认成功后，新设备会话 MUST 挂到恢复主体；两端 MUST 看到同一偏好与共同记录；任一端删除 MUST 在另一端立即停止引用。

#### Scenario: 双端一致

- **WHEN** 新设备确认恢复
- **THEN** 两端 `/subjects/me` 返回同一 `subject_id`，资料列表一致

#### Scenario: 跨设备删除

- **WHEN** 一端删除一条偏好
- **THEN** 另一端列表立即不含该项，更新返回 `410 object_deleted`

### Requirement: 恢复失败 MUST 保留访客最小模式

恢复码无效、挑战过期或会话已结束时，新设备 MUST 继续以访客完成本场，MUST NOT 展示任何旧资料。

#### Scenario: 挑战过期

- **WHEN** 确认时挑战已过期
- **THEN** 返回 400，会话仍是访客，不返回资料

#### Scenario: 会话结束

- **WHEN** 会话在恢复过程中结束
- **THEN** 确认被拒，用户可重新进入访客本场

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

# Spec Delta

## ADDED Requirements

### Requirement: 会话控制 MUST 支持「我的主队」属性

会话控制 MUST 接受可选的主队属性，取值为 `home`、`away` 或缺省（未选）；写入 MUST 走既有控制端点的会话凭据与版本校验，属性变化 MUST 让控制版本单调推进，旧版本写入 MUST 返回冲突而不是覆盖。会话结束后 MUST 拒绝该属性的写入，删除后 MUST NOT 返回。

#### Scenario: 写入主队推进版本

- **WHEN** 用户把主队设为 `home` 并提交当前版本
- **THEN** 会话返回新版本，后续读取包含 `home`

#### Scenario: 旧版本写入

- **WHEN** 客户端用已落后的版本提交主队
- **THEN** 返回版本冲突，主队保持原值

#### Scenario: 结束或删除后写入

- **WHEN** 会话已结束或已删除，客户端再提交主队
- **THEN** 写入被拒绝，且读取不再返回该属性

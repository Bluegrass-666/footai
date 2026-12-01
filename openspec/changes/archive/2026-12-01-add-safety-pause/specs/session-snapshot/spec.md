# Spec Delta

## ADDED Requirements

### Requirement: 快照 MUST 暴露安全开关

场次快照与会话快照 MUST 包含 `safety`：`voice`、`action`、`proactive` 三个布尔值与 `safety_version`。MUST NOT 包含运营人员、理由类别或候选内容。客户端读取到对应开关暂停时 MUST 停止该类型播放，并保留文字与控制入口。

#### Scenario: 暂停后的下一次读取

- **WHEN** 声音暂停生效
- **THEN** 快照 `safety.voice` 为 true，客户端停止声音，文字仍可读

#### Scenario: 解除暂停

- **WHEN** 恢复确认完成
- **THEN** 快照 `safety.voice` 为 false，`safety_version` 递增

# Spec Delta

## MODIFIED Requirements

### Requirement: 主动提醒 MUST 同时满足部署开关与会话授权

主动提醒 MUST 只在部署开关 `FEATURE_PROACTIVE_COMPANION` 与会话级 `allow_proactive` 同时为真时产生。任一为假时 MUST NOT 产生投递；`allow_proactive` 默认 false，随会话删除。`safety.proactive` 暂停 MUST 与两者取「与」：暂停时不主动。

回放解说 SHALL 是与主动提醒并列的另一条投递路径：它由 `REPLAY_COMMENTARY` 控制，
以用户点击回放作为授权来源，MUST NOT 依赖 `FEATURE_PROACTIVE_COMPANION` 或
`allow_proactive`；但它 MUST 同样遵守 `safety.proactive` 暂停与分类授权之外的用户控制
（安静、仅文字、结束、删除）。

#### Scenario: 未授权

- **WHEN** 会话 `allow_proactive=false`
- **THEN** 不产生任何主动投递，用户主动提问不受影响

#### Scenario: 部署开关关闭

- **WHEN** `FEATURE_PROACTIVE_COMPANION=false`
- **THEN** 即使会话授权为真也不产生主动提醒投递

#### Scenario: 回放解说与主动提醒互不牵连

- **WHEN** `FEATURE_PROACTIVE_COMPANION=false` 且 `REPLAY_COMMENTARY=true`，用户点了回放
- **THEN** 回放解说照常产出
- **AND** 不产生任何其它主动提醒

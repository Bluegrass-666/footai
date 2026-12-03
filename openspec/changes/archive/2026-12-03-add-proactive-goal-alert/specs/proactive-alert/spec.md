# Spec Delta

## Purpose

定义进球确认主动提醒的双重授权、单一节点、模板文案、配额与抑制规则，使用户只在明确允许时收到少量、可预期、可立即关闭的提醒。

## ADDED Requirements

### Requirement: 主动提醒 MUST 同时满足部署开关与会话授权

主动提醒 MUST 只在部署开关 `FEATURE_PROACTIVE_COMPANION` 与会话级 `allow_proactive` 同时为真时产生。任一为假时 MUST NOT 产生投递；`allow_proactive` 默认 false，随会话删除。`safety.proactive` 暂停 MUST 与两者取「与」：暂停时不主动。

#### Scenario: 未授权

- **WHEN** 会话 `allow_proactive=false`
- **THEN** 不产生任何主动投递，用户主动提问不受影响

#### Scenario: 部署开关关闭

- **WHEN** `FEATURE_PROACTIVE_COMPANION=false`
- **THEN** 即使会话授权为真也不产生投递

### Requirement: 第一版只允许进球确认且文案 MUST 来自登记模板

主动提醒 MUST 只针对「进球已被确认」这一节点。文案 MUST 来自登记模板，至少覆盖有比分与无比分两种；MUST NOT 由模型生成，MUST NOT 追问、庆祝或评价。同一事实版本 MUST 只提醒一次。

#### Scenario: 进球确认

- **WHEN** 进球事实确认且资格为 deliver
- **THEN** 投递一条模板文案，含当前比分；不追问

#### Scenario: 无比分

- **WHEN** 进球确认但比分暂不可确认
- **THEN** 使用无比分模板，不编造数字

### Requirement: 配额与冷却 MUST 强制

每个会话 MUST 最多投递 2 条主动提醒；两次之间 MUST 间隔至少 90 秒；用户说话或输入后 30 秒内 MUST NOT 主动。超过配额时 MUST 静默抑制并记录原因。

#### Scenario: 第三次进球

- **WHEN** 本场已投递 2 条主动提醒，又有一粒进球确认
- **THEN** 不再投递，记录配额抑制

#### Scenario: 用户刚说话

- **WHEN** 用户 20 秒前刚发过消息
- **THEN** 不主动，等待冷却结束

### Requirement: 抑制条件 MUST 优先于主动

安静、低动态、结束、暂停、冲突或待确认、严格防剧透不可见、共享显示时 MUST NOT 主动。仅文字（静音）MUST NOT 阻止纯文字提醒，因为提醒本身不发声。用户关闭授权 MUST 立即取消本会话所有未送达提醒，且 MUST NOT 追问原因或重新开启。

#### Scenario: 安静模式

- **WHEN** 会话处于安静
- **THEN** 不产生主动提醒

#### Scenario: 仅文字

- **WHEN** 会话静音但未选择安静
- **THEN** 仍可收到纯文字提醒，不触发声音

#### Scenario: 一键关闭

- **WHEN** 用户关闭主动提醒
- **THEN** 队列中的投递取消，之后不再产生

### Requirement: 提醒 MUST 只发文字且不补播

主动提醒 MUST 以文字投递，MUST NOT 触发声音合成或强舞台动作。重连、刷新或服务恢复后 MUST NOT 补播已过期或已投递的提醒。

#### Scenario: 重连

- **WHEN** 用户重连后读取
- **THEN** 不重复播放旧提醒

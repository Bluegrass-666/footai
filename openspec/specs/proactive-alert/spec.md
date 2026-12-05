# proactive-alert Specification

## Purpose

定义进球确认主动提醒的双重授权、单一节点、模板文案、配额与抑制规则，使用户只在明确允许时收到少量、可预期、可立即关闭的提醒。

## Requirements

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

### Requirement: 分类授权 MUST 与总开关取「与」

会话 MUST 保存 `proactive_kinds` 子集（`goal / key_decision / correction`），默认只含 `goal`。主动提醒 MUST 同时满足部署开关、`allow_proactive` 总开关与对应类别；关闭某类 MUST NOT 影响其它类别。分类选择 MUST 随会话删除，MUST NOT 跨场沿用。

#### Scenario: 只授权进球

- **WHEN** `proactive_kinds=["goal"]`，红牌确认
- **THEN** 不提醒红牌，进球仍提醒

#### Scenario: 关闭更正类

- **WHEN** 用户取消 `correction`
- **THEN** 已推送事件的更正不再提醒，时间线仍保留记录

### Requirement: 主动提醒 MUST 限于登记的关键事件

主动提醒只允许以下节点：进球确认、红牌、点球判给/撤销、VAR 改判，以及本会话已推送事件的更正/撤回。黄牌与换人 MUST NOT 默认推送。文案 MUST 来自登记模板，MUST NOT 由模型生成，MUST NOT 追问或庆祝。

#### Scenario: 红牌

- **WHEN** 红牌确认且 `key_decision` 已授权
- **THEN** 投递一条模板，含队伍与球员

#### Scenario: 点球撤销

- **WHEN** 点球判给被撤销
- **THEN** 投递撤销模板，不把它说成新的判罚

#### Scenario: 黄牌

- **WHEN** 只有黄牌确认
- **THEN** 不主动提醒

### Requirement: 更正 MUST 只针对已送达事件

更正或撤回提醒 MUST 只在本会话此前已送达同一 `event_key` 的事件时产生；MUST NOT 对未推送过的历史事件发「刚才那条」。更正文案 MUST 说明是哪条被更正或撤回，MUST NOT 倾倒内部争议细节。同一事件 + 状态 MUST 只提醒一次。

#### Scenario: 更正已推送进球

- **WHEN** 本会话收到过某进球提醒，随后该进球被更正
- **THEN** 投递「此前那条已更正」模板，含新比分

#### Scenario: 未推送事件被撤回

- **WHEN** 某事件从未推送给本会话，随后被撤回
- **THEN** 不产生更正提醒，时间线仍标已撤回

### Requirement: 配额与冷却 MUST 强制

每个会话 MUST 最多投递 3 条主动提醒；两次之间 MUST 间隔至少 90 秒；用户说话或输入后 30 秒内 MUST NOT 主动。超过配额时 MUST 按优先级保留高影响提醒（进球 > 红牌/点球 > 更正），其余静默抑制并记录原因。

#### Scenario: 第三次进球

- **WHEN** 本场已投递 3 条主动提醒，又有一粒进球确认
- **THEN** 不再投递，记录配额抑制

#### Scenario: 配额已满

- **WHEN** 进球与红牌同时待投且只剩 1 条配额
- **THEN** 优先投进球，红牌记录配额抑制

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

### Requirement: 提醒文案 MAY 按主队偏向且 MUST 与事实快照一致

本场已选主队时，主动提醒的措辞 MAY 偏向该队：该队进球分享喜悦，对方进球给予鼓励。文案 MUST 保留真实队名、比分与进球方，MUST NOT 因偏好改变事实数值或归属；MUST NOT 出现对未发生结果的确定性断言。未选主队时 MUST 保持现有的中性模板。

#### Scenario: 主队进球提醒

- **WHEN** 已选主队且该队进球被确认，提醒投递
- **THEN** 文案包含喜悦语气、真实进球方与当前比分

#### Scenario: 对方进球提醒

- **WHEN** 已选主队且对方进球被确认，提醒投递
- **THEN** 文案给出鼓励但不预测结果，比分与进球方仍与快照一致

#### Scenario: 未选主队

- **WHEN** 本场未选主队
- **THEN** 提醒沿用现有中性文案，不加入偏向任何一队的措辞

# Spec Delta

## REMOVED Requirements

### Requirement: 第一版只允许进球确认且文案 MUST 来自登记模板

**Reason**: 触发面扩展到红牌、点球/VAR 与已推送事件的更正/撤回。

**Migration**: 由「主动提醒 MUST 限于登记的关键事件」与「更正 MUST 只针对已送达事件」取代；进球模板与行为保持不变。

## MODIFIED Requirements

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

## ADDED Requirements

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

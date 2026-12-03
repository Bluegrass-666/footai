# Spec Delta

## REMOVED Requirements

### Requirement: 会话范围的快照 MUST 只暴露三个槽位且不泄露候选内容

**Reason**: 运行时快照需要覆盖新增的红黄牌、换人与裁判判罚，并提供有界事件列表供问答引用。

**Migration**: 由新 Requirement「会话范围的快照 MUST 受槽位白名单约束且不泄露候选内容」取代；既有 `confirmed_slots / pending_slots` 字段与含义保持不变，新增字段对旧客户端可忽略。

## ADDED Requirements

### Requirement: 会话范围的快照 MUST 受槽位白名单约束且不泄露候选内容

面向陪看运行时的只读快照 MUST 只投影 `match_stage`、`goal_event`、`match_end`、`card_event`、`substitution`、`referee_decision` 六类。已确认事件 MUST 以有界 `recent_events` 提供（最近 20 条，按分钟倒序）；候选或冲突 MUST 只给槽位名与原因，MUST NOT 给候选内容、来源细节或倾向性描述。MUST NOT 因请求方要求而放宽或返回历史版本。

#### Scenario: 冲突中的判罚

- **WHEN** `referee_decision` 槽位存在 open 冲突簇
- **THEN** 待确认列表只给出槽位名与 `reason=conflict`，事件列表不出现该判罚

#### Scenario: 严格防剧透

- **WHEN** 会话处于严格防剧透档位且该事件对本会话不可见
- **THEN** 该事件不出现在已确认列表或事件列表，响应只说明当前无法展示

#### Scenario: 有界事件列表

- **WHEN** 已确认事件超过 20 条
- **THEN** `recent_events` 只返回最近 20 条，按分钟倒序，不含候选或冲突内容

#### Scenario: 请求更早的版本

- **WHEN** 请求方要求返回"上一版快照"或未经认证的历史位置
- **THEN** 服务拒绝，只返回当前账本位置对应的版本

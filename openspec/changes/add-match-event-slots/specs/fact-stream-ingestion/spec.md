# Spec Delta

## MODIFIED Requirements

### Requirement: 回放脚本 MUST 受槽位与动作白名单约束

脚本 MUST 只使用 `match_stage`、`goal_event`、`match_end`、`card_event`、`substitution`、`referee_decision` 六个槽位与 `upsert`、`correct`、`retract` 三个动作；其他槽位或动作 MUST 被拒绝并记录可解释原因，不进入确认。驱动 MUST NOT 发起任何网络请求。

#### Scenario: 白名单外槽位

- **WHEN** 脚本包含 `lineup_event` 之类未登记的槽位
- **THEN** 追加拒绝条目并记录原因，账本不出现该类型的确认

#### Scenario: 白名单外动作

- **WHEN** 脚本使用未知动作
- **THEN** 追加拒绝条目并记录原因，不执行写入

#### Scenario: 投递新增事件

- **WHEN** 脚本投递黄牌、换人或判罚候选
- **THEN** 按可累加事件规则确认或进入冲突，非进球事件不改变比分

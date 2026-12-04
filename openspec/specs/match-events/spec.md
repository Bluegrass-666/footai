# match-events Specification

## Purpose

定义比赛事件的类型、最小载荷、可累加身份与确认状态，使账本、投影、时间线和问答对同一事件使用同一套语义，并让未确认或矛盾的判罚保持不确定。

## Requirements

### Requirement: 事件类型 MUST 受登记约束

比赛事件 MUST 使用登记类型之一：`goal_event`、`card_event`、`substitution`、`referee_decision`、`match_stage`、`match_end`。新增类型 MUST 先更新登记与载荷校验，MUST NOT 接受未登记类型。

#### Scenario: 未登记类型

- **WHEN** 候选使用登记之外的事件类型
- **THEN** 追加拒绝条目并记录原因，不进入确认

### Requirement: 可累加事件 MUST 以 event_key 为身份

`goal_event`、`card_event`、`substitution`、`referee_decision` 是可累加事件：不同 `event_key` MUST 并存；同一 `event_key` 重复且内容一致 MUST 视为同一事件；同一 `event_key` 内容矛盾 MUST 进入冲突处理，MUST NOT 再确认一条。

#### Scenario: 两张黄牌

- **WHEN** 同一球员在不同分钟得到两张黄牌
- **THEN** 两条事件并存，互不覆盖

#### Scenario: 重复投递

- **WHEN** 同一 `event_key` 以相同内容再次到达
- **THEN** 不新增事件，不改变已确认状态

#### Scenario: 同键矛盾

- **WHEN** 同一 `event_key` 的牌色或判罚结论不同
- **THEN** 建立冲突簇，保持等待，不产生新的确定性结论

### Requirement: 事件载荷 MUST 只含公开比赛事实

载荷 MUST 限制在公开比赛事实：队伍、分钟、球员公开姓名、牌色、上场/下场、判罚类型与 `event_key`。MUST NOT 存照片、伤情、联系方式、用户资料或任何非公开个人资料。

#### Scenario: 载荷越界

- **WHEN** 载荷包含非公开个人资料或媒体链接
- **THEN** 拒绝该条目，不写入账本

### Requirement: 事件状态 MUST 复用账本五态

事件状态 MUST 为 `confirmed / pending / source_conflict / corrected / retracted` 之一；「争议」MUST 通过状态表达，MUST NOT 新增独立的争议事件类型。

#### Scenario: 有争议的判罚

- **WHEN** 点球判罚存在来源矛盾
- **THEN** 事件保持冲突状态，时间线显示确认中，问答不得断言判罚成立

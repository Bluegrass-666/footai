# fact-ledger Specification

## Purpose

定义只追加的事实账本、事实槽位与候选确认规则，使每一次影响用户端的比赛变化都有来源、版本、责任与追加位置。

## Requirements

### Requirement: 账本 MUST 只追加且位置唯一

每条记录 MUST 作为新条目加入 `fact_ledger_entries`；MUST NOT 更新或删除旧条目。每场 `position` MUST 单调递增且 `(match_id, position)` 唯一；`operation_id` MUST 全局唯一。

#### Scenario: 重复写入

- **WHEN** 同一 `operation_id` 再次提交
- **THEN** 返回首次结果，不追加第二条

#### Scenario: 并发追加

- **WHEN** 两个请求同时追加同一场次
- **THEN** 只有一个获得下一个 position，另一个收到状态已变化

### Requirement: 事实槽位 MUST 受白名单约束

本轮只接受 `match_stage`、`goal_event`、`match_end`、`card_event`、`substitution`、`referee_decision`；MUST NOT 提供可写的 `score` 槽位。载荷 MUST 按槽位校验；未知槽位 MUST 被拒绝。

#### Scenario: 非法槽位

- **WHEN** 候选使用白名单外的槽位
- **THEN** 追加拒绝条目并返回可解释原因，不进入确认

### Requirement: 可累加事件 MUST 按键去重且不互相冲突

`goal_event`、`card_event`、`substitution`、`referee_decision` 是可累加槽位：不同 `event_key` MUST 并存；同一 `event_key` 内容一致 MUST 不重复追加确认；同一 `event_key` 内容矛盾 MUST 建冲突簇。`match_stage` 与 `match_end` 仍是状态槽位，载荷不同即互斥的既有语义不变。

#### Scenario: 两张牌并存

- **WHEN** 同队两名球员先后得到黄牌
- **THEN** 两条确认条目并存，不建冲突簇

#### Scenario: 同键重复

- **WHEN** 同一 `event_key` 的换人候选再次到达
- **THEN** 返回不变结果，不追加第二条确认

#### Scenario: 同键矛盾

- **WHEN** 同一 `event_key` 的判罚候选在两份来源中结论不同
- **THEN** 建冲突簇，保持等待，不自动确认

### Requirement: 候选确认 MUST 无冲突才自动

字段完整、场次存在、来源为已登记 S3 的候选，在目标槽位没有有效确认且未配置运营名册时 MAY 自动确认；若已配置运营名册，候选 MUST 经草稿与独立复核才能确认，MUST NOT 自动确认。若与有效确认互斥 MUST NOT 确认，改为建立冲突簇。

#### Scenario: 第一粒进球

- **WHEN** 主队进球候选无冲突
- **THEN** 追加确认条目，快照出现 1:0 与 confirmed

#### Scenario: 重复进球

- **WHEN** 同一 `event_key` 的候选再次出现
- **THEN** 不重复计分，不产生第二条确认

#### Scenario: 运营模式下不自动确认

- **WHEN** 已配置运营名册，一条无冲突候选进入
- **THEN** 系统只记录候选，不追加确认，等待草稿与复核

### Requirement: 比分 MUST 只由有效进球投影

快照比分 MUST 由确认或更正的 `goal_event` 累加得出；MUST NOT 接受直接写比分；同一 `event_key` MUST 只贡献一次；非进球事件 MUST NOT 改比分。

#### Scenario: 非进球事件

- **WHEN** 确认一条 `match_stage` 变化
- **THEN** 比分不变

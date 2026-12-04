# fact-timeline Specification

## Purpose

定义面向用户的只读事件时间线：用户主动查看时，能看到已确认、已更正与已撤回的比赛事件及其比分关系，同时看不到候选、来源细节或账本内部条目。

## Requirements

### Requirement: 时间线 MUST 只返回公共事实

时间线 MUST 返回已确认、已更正与已撤回事件，以及待确认槽位名与原因；MUST NOT 返回候选载荷、冲突成员、来源凭据、来源版本号或账本条目原文。

#### Scenario: 已确认事件

- **WHEN** 场次存在已确认进球
- **THEN** 时间线返回该事件的时间、类型、比分影响与状态

#### Scenario: 待确认槽位

- **WHEN** 某槽位存在未决冲突
- **THEN** 时间线只给出槽位名与原因，不给出候选内容

### Requirement: 时间线 MUST 区分新事件类型并给出最小详情

时间线 MUST 为 `card_event`、`substitution`、`referee_decision` 返回 `kind`（`card / substitution / decision`）与最小 `detail`：牌色、上场/下场球员、判罚类型。`detail` MUST 只含公开比赛事实；未知类型 MUST 中性返回，MUST NOT 猜测语义或补造字段。已撤回与已更正事件 MUST 保留可读状态。

#### Scenario: 黄牌

- **WHEN** 读取一条已确认黄牌
- **THEN** 返回 `kind=card`、牌色与球员名，状态为已确认

#### Scenario: 换人

- **WHEN** 读取一条已确认换人
- **THEN** 返回 `kind=substitution` 与上场/下场球员名

#### Scenario: 判罚

- **WHEN** 读取一条已确认点球判罚
- **THEN** 返回 `kind=decision` 与判罚类型；比分不变

#### Scenario: 已撤回的牌

- **WHEN** 一张已确认黄牌被撤回
- **THEN** 事件状态为已撤回，历史记录保留，详情仍可读

### Requirement: 时间线 MUST 与快照版本一致

时间线 MUST 复用既有投影与快照版本，`snapshot_version` 与 `ledger_position` MUST 来自同一次读取，MUST NOT 混合不同时刻的值或实现第二套过滤逻辑。

#### Scenario: 更正后读取

- **WHEN** 已确认进球被更正
- **THEN** 时间线返回更正后的事件与对应快照版本，比分影响与新快照一致

### Requirement: 时间线 MUST 按账本位置分页

时间线 MUST 支持 `after_position` 与 `limit`；`limit` MUST 有上限并在超限时收缩而不是报错；未知场次 MUST 返回 404。

#### Scenario: 分页

- **WHEN** 请求指定 `after_position` 与 `limit`
- **THEN** 只返回位置更大的事件，数量不超过上限

#### Scenario: 未知场次

- **WHEN** 请求不存在的场次
- **THEN** 返回 404，不生成空场次或默认比分

### Requirement: 时间线状态 MUST 用文字标签表达

每条事件的状态 MUST 以文字标签返回（已确认 / 已更正 / 已撤回 / 确认中），MUST NOT 只通过颜色、图标或动效区分。

#### Scenario: 撤回事件

- **WHEN** 读取一条已撤回事件
- **THEN** 返回的 `status` 为 `retracted`，并带可读的状态说明

### Requirement: 来源异常 MUST NOT 阻断时间线读取

来源停止、健康异常或不再更新时，时间线 MUST 仍返回最后已确认的公共事实与更新时间；MUST NOT 因来源异常伪造新事件或隐藏已确认事件。

#### Scenario: 来源停止

- **WHEN** `demo-replay` 被置为 `stopped` 后读取时间线
- **THEN** 返回既有已确认事件与更新时间，不新增事件

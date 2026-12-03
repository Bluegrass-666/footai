# fact-visibility Specification

## Purpose

定义用户端如何读取比分与完整性状态，确保用户知道事实处于确认、等待、更正还是撤回，而看不到内部候选或账本。

## Requirements

### Requirement: 快照 MUST 同时给出比分与状态

快照读取 MUST 返回比分、`completeness`、`ledger_position`、`updated_at` 与必要的 `note`；MUST NOT 返回候选、冲突成员、来源细节或账本条目。

#### Scenario: 已确认

- **WHEN** 快照为 confirmed
- **THEN** 显示比分与"已确认"

#### Scenario: 等待或冲突

- **WHEN** 快照为 waiting 或 conflicted
- **THEN** 显示"比分确认中"，不显示互斥数字

### Requirement: 更正与撤回 MUST 可理解且不静默

`corrected` MUST 显示新比分并说明已更正；`retracted` MUST 显示比分回退并说明此前事件已撤回；MUST NOT 只替换数字。

#### Scenario: 撤回后

- **WHEN** 用户刷新已撤回事件的场次
- **THEN** 看到回退后的比分与"此前事件已撤回"，旧事件不再出现

### Requirement: 客户端 MUST 不推送、不暴露内部对象

本轮 MUST 只在进入页与房间页加载时读取一次快照；用户 MAY 主动读取只读事件时间线；MUST NOT 建立实时推送、候选列表或账本条目级查看入口；时间线 MUST 只含已确认、已更正与已撤回事件及待确认槽位名，MUST NOT 暴露候选载荷、来源细节或账本条目；共享显示 MUST 仍只看到公开快照。

#### Scenario: 共享显示

- **WHEN** 共享会话读取快照
- **THEN** 只得到比分与状态，不含任何私人或内部字段

#### Scenario: 主动读取时间线

- **WHEN** 用户主动打开事件时间线
- **THEN** 只得到公共事件与待确认槽位名，不含候选、来源细节或账本条目

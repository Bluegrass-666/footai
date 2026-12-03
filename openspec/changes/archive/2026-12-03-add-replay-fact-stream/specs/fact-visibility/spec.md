# Spec Delta

## MODIFIED Requirements

### Requirement: 客户端 MUST 不推送、不暴露内部对象

本轮 MUST 只在进入页与房间页加载时读取一次快照；用户 MAY 主动读取只读事件时间线；MUST NOT 建立实时推送、候选列表或账本条目级查看入口；时间线 MUST 只含已确认、已更正与已撤回事件及待确认槽位名，MUST NOT 暴露候选载荷、来源细节或账本条目；共享显示 MUST 仍只看到公开快照。

#### Scenario: 共享显示

- **WHEN** 共享会话读取快照
- **THEN** 只得到比分与状态，不含任何私人或内部字段

#### Scenario: 主动读取时间线

- **WHEN** 用户主动打开事件时间线
- **THEN** 只得到公共事件与待确认槽位名，不含候选、来源细节或账本条目

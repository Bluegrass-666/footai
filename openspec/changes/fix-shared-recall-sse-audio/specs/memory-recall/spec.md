# Spec Delta

## ADDED Requirements

### Requirement: 召回版本 MUST 覆盖全部可召回对象与许可状态

`recall_version` MUST 在任一对象版本、暂停或删除状态、撤回屏障、以及影响召回资格的许可状态变化时改变。MUST NOT 只取最大对象版本，导致低版本对象被暂停或某项许可被撤回时版本保持不变。

#### Scenario: 暂停非最大版本偏好

- **WHEN** 用户有版本 3 与版本 2 两项偏好，暂停版本 2
- **THEN** 下一次召回返回的 `recall_version` 与暂停前不同

#### Scenario: 撤回许可

- **WHEN** 用户在生成期间撤回某一类召回许可
- **THEN** 呈现前复核发现版本变化，丢弃召回内容并按无记忆作答

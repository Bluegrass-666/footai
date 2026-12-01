# Spec Delta

## ADDED Requirements

### Requirement: 实时增量 MUST 复用快照版本规则

实时通道送达的变化 MUST 与轮询使用同一套版本判定：版本低于当前值的增量 MUST 被丢弃且不闪回，版本相同 MUST NOT 改变事实内容，只有更高版本才采用。订阅内序号出现缺口时 MUST 进入“正在同步”并重取快照，MUST NOT 为实时通道另立一套版本或“已连接”判定。

#### Scenario: 实时增量低于当前版本

- **WHEN** 实时通道送达一条 `snapshot_version` 低于当前页面的变化
- **THEN** 客户端丢弃它，页面不回到旧比分

#### Scenario: 实时序号出现缺口

- **WHEN** 同一订阅收到不连续的 `sequence`
- **THEN** 客户端停止合并、重取快照，并用该快照继续

#### Scenario: 实时与轮询共存后切换

- **WHEN** 实时订阅建立后轮询被暂停，随后连接断开
- **THEN** 客户端恢复轮询，版本判定与中断前一致

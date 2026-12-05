# Spec Delta

## ADDED Requirements

### Requirement: 回放前重置 MUST 受开关控制且只作用于本场

`REPLAY_RESET_BEFORE_START` 为真时，启动回放前 MUST 先重置请求里的那一场。重置 MUST 在
单个事务内完成，且 MUST 只触及 `conflict_clusters`、`fact_ledger_entries`、
`match_snapshots` 三张表与该场次的行；随后 MUST 写入一条 `waiting` 快照（version 1、
比分为空），使房间从 0:0 开始。

开关为假时 MUST 与不带重置的行为完全一致；未被请求的场次 MUST NOT 被重置。

#### Scenario: 开关开启时从头播放

- **WHEN** 开关为真，请求启动一场已有账本数据的回放
- **THEN** 该场账本与快照先被清空并重建为 `waiting`
- **AND** 回放从 0:0 开始按脚本推进

#### Scenario: 开关关闭时保持原行为

- **WHEN** 开关为假，请求启动同一场
- **THEN** 不发生任何删除
- **AND** 行为与 `add-replay-admin` 完全一致

#### Scenario: 其它场次不受影响

- **WHEN** 重置 A 场并启动
- **THEN** B 场的账本与快照保持不变

### Requirement: 重置失败 MUST 不启动回放

重置在事务内失败时 MUST 返回 `503 reset_failed`，MUST NOT 启动回放，MUST NOT 留下部分删除
的结果（事务回滚）。

#### Scenario: 数据库不可用

- **WHEN** 重置过程中数据库不可用
- **THEN** 返回 `503 reset_failed`
- **AND** 该场账本与快照保持请求前的状态
- **AND** 没有回放在运行

### Requirement: 并发启动 MUST 不重置第二遍

同一场已有回放在跑时，请求 MUST 先得到 `409 replay_in_progress`，MUST NOT 触发重置；
重置只有在成功占住该场次的运行位之后才执行。

#### Scenario: 运行中重复点击

- **WHEN** 回放正在运行，再次请求启动同一场
- **THEN** 返回 `409 replay_in_progress`
- **AND** 正在运行的账本没有被清空

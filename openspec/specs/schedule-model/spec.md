# schedule-model Specification

## Purpose
定义场次与赛程的标准标识、时间与状态，使同一场比赛在改期、跨时区和未知映射下仍然可以被稳定识别和解释。

## Requirements

### Requirement: 场次 MUST 使用内部稳定标识

每场 MUST 有内部 `match_id`（ULID）；来源外部 ID MUST 只记录在 `fact_source_refs`，带 `mapping_version` 与有效期；MUST NOT 用外部 ID、球队名或时间拼接作为主键。

#### Scenario: 来源切换

- **WHEN** 同一场比赛由另一个来源提供
- **THEN** 通过映射表关联到同一 `match_id`，不新建重复场次

#### Scenario: 映射未知

- **WHEN** 球队或场次无法可靠映射
- **THEN** 保持 `unknown` 并进入复核，不自动选择"最像"的对象

### Requirement: 时间 MUST 区分原定、当前与可靠性

场次 MUST 保存 `kickoff_original`、`kickoff_original_tz`、`kickoff_original_raw`、`kickoff_current` 与 `time_status`（confirmed/tentative/unknown）。改期 MUST NOT 覆盖原定时间。

#### Scenario: 改期

- **WHEN** 来源给出新的开球时间
- **THEN** `kickoff_current` 更新，`kickoff_original` 保留，写入一条 `schedule_changes`

#### Scenario: 时区未知

- **WHEN** 来源未提供可识别时区
- **THEN** `time_status=unknown`，用户端显示"时间待确认"而不是倒计时

### Requirement: 场次状态 MUST 表达取消与中断

状态 MUST 至少支持 `scheduled`、`live`、`finished`、`postponed`、`cancelled`、`interrupted`；无法识别的来源状态 MUST 映射为未知，不得伪装为正常。

#### Scenario: 取消

- **WHEN** 来源确认取消
- **THEN** 状态变为 `cancelled`，旧时间不再作为当前计划

### Requirement: 改期 MUST 留下审计并可失效旧时间

每次创建、改期、取消或状态变化 MUST 写 `schedule_changes`；旧开球时间 MUST 只作为历史，任何消费方 MUST 能以版本判断其已失效。

#### Scenario: 旧时间失效

- **WHEN** 一场比赛改期后再次读取
- **THEN** 返回新时间；旧时间不出现在"当前计划"字段，也不触发任何触达

### Requirement: 写入 MUST 幂等

同一来源、同一 `source_version`、同一场次与变更类型的重复刷新 MUST 返回同一结果，不产生重复场次或重复变更行。

#### Scenario: 重复刷新

- **WHEN** 用同一 fixture 连续刷新两次
- **THEN** 场次与 `schedule_changes` 数量不变

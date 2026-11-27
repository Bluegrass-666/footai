# schedule-visibility Specification

## Purpose
定义用户端赛程列表的最小展示：本地时间、状态、更新时间与待确认表达，确保用户知道"几点、什么状态、信息何时更新"。

## Requirements

### Requirement: 列表 MUST 显示本地时间与更新时间

列表 MUST 按用户设备时区显示开球时间，并显示最后更新时间；用户 MUST 能区分"原定"与"当前计划"。

#### Scenario: 正常场次

- **WHEN** 用户打开比赛列表
- **THEN** 每场显示本地时间、状态与"最后更新于 HH:mm"

### Requirement: 不确定时间 MUST 显示待确认

`time_status` 为 `tentative` 或 `unknown` 时，MUST 显示"时间待确认"，MUST NOT 显示精确倒计时或把它包装成确定时间。

#### Scenario: 时区缺失

- **WHEN** 场次时区未知
- **THEN** 列表显示"时间待确认"，不显示倒计时

### Requirement: 改期 MUST 以新时间呈现

改期后列表 MUST 显示 `kickoff_current` 与新更新时间；MUST NOT 把旧时间作为当前计划，MUST NOT 用旧时间触发任何提示。

#### Scenario: 改期后

- **WHEN** 场次从 20:00 改为 21:30
- **THEN** 列表显示 21:30 与更新时间，旧 20:00 不再出现

### Requirement: 来源受限 MUST 说明更新时间

来源 `observing/restricted/stopped` 时，列表 MUST 显示"上次确认于…"，MUST NOT 显示新状态或制造实时感。

#### Scenario: 来源受限

- **WHEN** 来源进入 `restricted`
- **THEN** 列表保留最后确认信息与更新时间，不显示新比分或新开球状态

### Requirement: 本轮 MUST NOT 新增页面或触达

用户端 MUST 复用现有比赛列表；MUST NOT 新增赛程页、倒计时、预约或提醒入口。

#### Scenario: 范围检查

- **WHEN** 本轮验收
- **THEN** 没有新增路由或预约入口，列表字段之外无新增交互

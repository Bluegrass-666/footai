# Spec Delta

## ADDED Requirements

### Requirement: 共享设备的写入响应 MUST 走白名单投影

当会话处于共享显示或共享可见时，任何返回会话对象的响应（读取、控制、显示方式、暂停、结束）MUST 只含共享白名单字段；MUST NOT 返回 `subject_kind`、`started_at`、`last_seen_at`、`ended_reason` 等主体信息。

#### Scenario: 投屏时修改控制

- **WHEN** 共享显示下调用 `PATCH /v1/watch-sessions/{id}/controls`
- **THEN** 响应只含 `session_id`、`match_id`、`state`、`mode`、`quiet`、`text_only`、`low_motion`、`spoiler_mode`、`control_version`、时间字段、`display_mode`、`visibility_profile`、`voice_capability`

#### Scenario: 切回个人显示

- **WHEN** 用户从共享显示切回个人显示
- **THEN** 响应恢复完整字段；共享期间不因此获得任何额外资料

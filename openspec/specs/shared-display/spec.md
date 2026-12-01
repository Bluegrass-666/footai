# shared-display Specification

## Purpose

定义共享显示下的最小披露：大屏只拿到公开与低敏感字段，私人资源由服务端拒绝，切换回个人设备后恢复完整访问。

## Requirements

### Requirement: 共享显示 MUST 只返回白名单字段

共享显示或共享可见性下，会话响应 MUST 只包含 `session_id`、`match_id`、`state`、`mode`、控制档位、`control_version`、`expires_at`、`retained_until`、`display_mode`、`visibility_profile`；MUST NOT 返回 `subject_kind`、`last_seen_at`、开始/结束时间或任何主体信息。

#### Scenario: 抓取共享响应

- **WHEN** 会话处于共享显示，读取会话
- **THEN** 响应不含 `last_seen_at`、`subject_kind`、`started_at`、`ended_at`

#### Scenario: 共享下仍可用

- **WHEN** 会话处于共享显示
- **THEN** 读取会话返回 200，控制与保留时刻仍可见

### Requirement: 私人资源在共享显示下 MUST 被拒绝

偏好、主体、观察、共同记录与音频资源在共享显示或共享可见性下 MUST 返回 `403`；MUST NOT 用字段裁剪代替整体拒绝。音频资源包括合成请求、音频读取与播放状态查询；共享显示下 MUST NOT 建立合成任务，也 MUST NOT 返回任何音频字节。

#### Scenario: 共享下读取偏好

- **WHEN** 共享显示时请求 `/v1/preferences`
- **THEN** 返回 `403 unauthorized_scope`，响应不含任何偏好

#### Scenario: 共享下读取主体

- **WHEN** 共享显示时请求 `/v1/subjects/me`
- **THEN** 返回 `403`，不返回显示名或主体标识

#### Scenario: 共享下请求音频

- **WHEN** 会话处于共享显示，请求该回合的音频或播放状态
- **THEN** 返回 `403 unauthorized_scope`，响应不含音频字节与播放细节，也不建立合成任务

### Requirement: 切回个人 MUST 恢复完整访问

显示方式改回个人后，会话 MUST 恢复完整字段，私人资源 MUST 恢复可用。

#### Scenario: 往返切换

- **WHEN** 从共享切回个人
- **THEN** 会话响应重新包含 `last_seen_at` 与 `subject_kind`，偏好与共同记录可读

### Requirement: 共享响应 MUST NOT 含私人文本

共享会话响应 MUST NOT 出现显示名、偏好用途、提醒正文、共同记录摘要或任何用户输入。

#### Scenario: 文本泄露检查

- **WHEN** 用户已保存带特定文本的偏好与共同记录后切到共享
- **THEN** 会话响应体不包含这些文本或显示名

### Requirement: 共享设备的写入响应 MUST 走白名单投影

当会话处于共享显示或共享可见时，任何返回会话对象的响应（读取、控制、显示方式、暂停、结束）MUST 只含共享白名单字段；MUST NOT 返回 `subject_kind`、`started_at`、`last_seen_at`、`ended_reason` 等主体信息。

#### Scenario: 投屏时修改控制

- **WHEN** 共享显示下调用 `PATCH /v1/watch-sessions/{id}/controls`
- **THEN** 响应只含 `session_id`、`match_id`、`state`、`mode`、`quiet`、`text_only`、`low_motion`、`spoiler_mode`、`control_version`、时间字段、`display_mode`、`visibility_profile`、`voice_capability`

#### Scenario: 切回个人显示

- **WHEN** 用户从共享显示切回个人显示
- **THEN** 响应恢复完整字段；共享期间不因此获得任何额外资料

# Spec Delta

## MODIFIED Requirements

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

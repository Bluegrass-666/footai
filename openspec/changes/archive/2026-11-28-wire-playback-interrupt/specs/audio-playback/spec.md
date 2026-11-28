# Spec Delta

## ADDED Requirements

### Requirement: 用户端 MUST 在播放前后上报播放状态

用户端 MUST 在 `audio.ready` 被接受后、开始播放前上报 `armed`，在浏览器真正开始播放时上报 `playing`，在最后一段自然播完时上报 `ended`。每次上报 MUST 带会话标识、回合标识与当时的控制版本；缺少任一项时 director MUST 拒绝并保持原状态。

#### Scenario: 正常播放

- **WHEN** 一段音频通过资格核对并开始播放
- **THEN** director 依次收到 `armed` 与 `playing`，状态从 `idle` 进入 `playing`

#### Scenario: 最后一段播完

- **WHEN** 多段音频的最后一段自然结束，期间没有用户动作
- **THEN** director 收到 `ended`，`playback.changed` 的原因不得是用户停止

### Requirement: 开始播放前 MUST 向 director 复核且失败时 MUST 不出声

开始播放前，用户端 MUST 读取 director 的播放状态。director 不可达、返回 `blocked`、或上报因控制版本落后被拒绝时，用户端 MUST NOT 播放该段音频，MUST 保留文字，MUST NOT 用弹窗或音效提示。该复核覆盖播放状态与控制版本；事实与会话资格已由合成前、发事件前与取音频时核对。

#### Scenario: director 不可达

- **WHEN** 收到 `audio.ready` 但读取 director 失败或超时
- **THEN** 不播放，文字保持可见，输入框仍可用

#### Scenario: 状态为 blocked

- **WHEN** director 返回 `blocked`
- **THEN** 不播放，`playback.changed` 不新增 `playing`，用户只看到文字

### Requirement: 用户停止与离开 MUST 在 3 秒内让 director 读到 stopped

用户点停止、关闭声音、切走窗口、结束本场时，用户端 MUST 先本地静音并清空队列，再上报 `stopped`，MUST NOT 等待服务端确认。上报完成或失败都不得改变本地已静音的结果；director 的该会话状态 MUST 在 3 秒内可读到 `stopped`。

#### Scenario: 播放中点停止

- **WHEN** 音频播放中用户点击停止
- **THEN** 200 毫秒内本地无声；3 秒内 `GET /v1/playback/{session_id}` 返回 `stopped`

#### Scenario: 切走窗口

- **WHEN** 页面不可见导致播放器停止
- **THEN** 用户端上报 `stopped`，不补播，文字保留

## MODIFIED Requirements

### Requirement: 两个事件 MUST 有真实发射点且不得越过取消

`audio.ready` 与 `playback.changed` MUST 在登记的事件清单里各有一个真实发射点。`audio.ready` MUST NOT 在回合已取消、会话已结束或音频已作废时发出；`playback.changed` MUST 携带状态与原因类别，MUST NOT 携带正文。CP3 内 `playback.changed` 的发射点是 director 的结构化日志，MUST NOT 要求它出现在回合 SSE；把该事件送入用户可见的实时通道属于 55 号。

#### Scenario: 已取消回合

- **WHEN** 回合处于 `cancelled`，合成结果随后就绪
- **THEN** 不发 `audio.ready`，事件流中不出现任何音频事件

#### Scenario: 事件可观测

- **WHEN** 一次正常回合完成合成并开始播放
- **THEN** 回合事件流出现 `audio.ready`，director 日志出现带状态与原因的 `playback.changed`，两者均可被场景脚本断言

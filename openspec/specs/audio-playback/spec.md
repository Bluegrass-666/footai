# audio-playback Specification

## Purpose

定义"这段音频现在还能不能播"：资格由哪些条件合成、在哪些时点重算、停止由谁生效、状态记录在哪里。它保证声音永远服从用户控制，且每一处静音都有单一事实源。

## Requirements

### Requirement: 播放资格 MUST 由八个条件合取，并在四个时点各核对一次

可播放 MUST 同时满足：回合仍存在、会话未结束、控制版本等于语音包版本、用户仍允许声音、当前模式未收缩为安静或低动态、事实快照仍匹配、音频未过期、没有更高优先级的用户输入或风险暂停。核对 MUST 发生在合成前、合成完成后发事件前、开始播放前、播放中；任一条件不满足 MUST 不播放，并 MUST 保留文字。

#### Scenario: 合成后版本变化

- **WHEN** 音频已就绪，但控制版本在发事件前被推进
- **THEN** 音频作废，不出现 `audio.ready`，用户只看到文字

#### Scenario: 播放中事实更正

- **WHEN** 播放中事实快照版本变化
- **THEN** 立即停止播放，文字换成最小更正或保持已呈现内容，MUST NOT 继续播放

### Requirement: 共享显示与关闭声音时 MUST NOT 播放

会话 `display_mode != personal`、用户关闭声音或本场静音时，音频端点 MUST 返回 `403 unauthorized_scope`，播放器 MUST NOT 发起播放。界面 MUST NOT 用弹窗或音效提示"声音不可用"。

#### Scenario: 投屏时请求音频

- **WHEN** 会话处于共享显示，请求该回合音频
- **THEN** 返回 `403`，响应不含音频字节，界面无错误弹窗

#### Scenario: 用户关闭声音

- **WHEN** 用户把声音开关关掉后收到 `audio.ready`
- **THEN** 不播放，文字保持可见，开关状态不因事件被改回

### Requirement: 用户停止 MUST 本地立即生效且迟到音频 MUST NOT 播放

用户点停止、说停、切安静、结束本场、切走窗口或拔耳机时，播放器 MUST 在本地立即静音并再上报服务端，MUST NOT 等待服务端确认。停止后到达的音频 MUST 被丢弃，MUST NOT 补播。

#### Scenario: 播放中点停止

- **WHEN** 音频正在播放，用户点击停止
- **THEN** 200 毫秒内本地无声，3 秒内播放状态收敛为 `stopped`，文字不受影响

#### Scenario: 停止后音频才就绪

- **WHEN** 用户在合成完成前停止，音频随后就绪
- **THEN** 该音频作废，不出现 `audio.ready`，用户不再听到任何声音

### Requirement: 播放状态 MUST 由 director 持有且迁移受限

director MUST 维护 `idle/armed/playing/stopped/ended/blocked` 六态，并作为资格核对的单一事实源。`stopped` 必须区别于 `ended`：前者由用户动作或版本变化引起，后者为自然播完。任何状态 MUST NOT 从 `stopped`/`ended` 直接回到 `playing`。

#### Scenario: 自然播完

- **WHEN** 音频播放到结尾且期间无用户动作
- **THEN** 状态为 `ended`，MUST NOT 记为 `stopped`

#### Scenario: 非法迁移

- **WHEN** 已 `stopped` 的回合收到"开始播放"上报
- **THEN** 拒绝迁移，状态保持 `stopped`

### Requirement: 降级 MUST 只向更保守方向自动发生且恢复不补播

语音故障、超时、连续失败 MUST 使本场转入更保守级别（L1 无声）；恢复 MUST 重新核对资格，MUST NOT 自动补播降级期间错过的音频（CP3a 以 `TTS_MODE=stub` 验证行为，不接真模型）。

#### Scenario: 合成连续失败

- **WHEN** 同一回合合成连续失败三次
- **THEN** 本场转为无声降级，文字与输入框不受影响，之后不再请求合成

### Requirement: 两个事件 MUST 有真实发射点且不得越过取消

`audio.ready` 与 `playback.changed` MUST 在登记的事件清单里各有一个真实发射点。`audio.ready` MUST NOT 在回合已取消、会话已结束或音频已作废时发出；`playback.changed` MUST 携带状态与原因类别，MUST NOT 携带正文。CP3 内 `playback.changed` 的发射点是 director 的结构化日志，MUST NOT 要求它出现在回合 SSE；把该事件送入用户可见的实时通道属于 55 号。

#### Scenario: 已取消回合

- **WHEN** 回合处于 `cancelled`，合成结果随后就绪
- **THEN** 不发 `audio.ready`，事件流中不出现任何音频事件

#### Scenario: 事件可观测

- **WHEN** 一次正常回合完成合成并开始播放
- **THEN** 回合事件流出现 `audio.ready`，director 日志出现带状态与原因的 `playback.changed`，两者均可被场景脚本断言

### Requirement: 多段音频 MUST 按序播放且不留重叠

同一回合的多段音频 MUST 按段序号顺序播放；相邻两段之间 MUST NOT 重叠，也 MUST NOT 因提前到达而被丢弃。只有最后一段播完，播放状态才 MUST 进入 `ended`。

#### Scenario: 第二段先就绪

- **WHEN** 首段正在播放，第二段先达到可播放状态
- **THEN** 第二段排队等待，首段播完后立即接上

#### Scenario: 全部结束

- **WHEN** 最后一段播放完毕
- **THEN** 播放状态进入 `ended`，面板恢复可发送

### Requirement: 停止与结束 MUST 清空播放队列

用户停止、静音、结束本场时，正在播放的音频 MUST 立即停止，队列中未播放的段 MUST 被丢弃，且 MUST NOT 在之后补播。

#### Scenario: 首段播放中停止

- **WHEN** 首段播放时用户点停止
- **THEN** 立即静音，第二段不再播放，状态为 `stopped`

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

### Requirement: 同一部署 MUST 同一时刻最多允许两个语音会话出声

`services/tts` MUST 维护部署级语音租约，最多 `TTS_VOICE_SLOTS`（默认 2）个会话同时出声：前两个请求合成的不同会话获得槽位；槽位已满时，后续会话 MUST 收到 `409 voice_in_use`，且 MUST NOT 建立合成任务、MUST NOT 占用引擎。同一会话的多段合成 MUST 继续放行并刷新自己的槽位。租约 MUST 在 15 秒无新请求后过期，过期后其他会话 MAY 接管。companion MUST NOT 把 `voice_in_use` 计入连续失败或触发冷却；文字 MUST 正常呈现，并 MUST 发出 `session.degraded`（原因 `voice_in_use`）。用户端 MUST 用状态行说明「另一位正在使用声音，本句只有文字」，MUST NOT 使用弹窗或音效。

#### Scenario: 前两个会话获得声音

- **WHEN** 会话 A 请求合成且当前无租约，会话 B 随后也请求合成
- **THEN** A、B 都合成正常，各自持有槽位 15 秒

#### Scenario: 第三个会话被拒

- **WHEN** A、B 已占满两个槽位，会话 C 请求合成
- **THEN** C 收到 `409 voice_in_use`，不建立任务；C 的文字正常，界面出现状态行说明

#### Scenario: 同一会话多段

- **WHEN** A 持有租约并连续请求第 1、2、3 段
- **THEN** 三段都放行，租约持续刷新，不额外占用槽位

#### Scenario: 租约过期后换人

- **WHEN** A 停止请求超过 15 秒后 C 请求合成
- **THEN** C 获得槽位并正常出声

#### Scenario: 准入拒绝不计失败

- **WHEN** companion 收到 `voice_in_use`
- **THEN** 不增加失败计数、不进入冷却，文字保留，发出 `session.degraded` 原因 `voice_in_use`

### Requirement: 播放失败 MUST 结束本轮声音并恢复可用

获取音频失败或浏览器拒绝播放时，客户端 MUST 停止本轮剩余音频、清除「正在说话」状态并恢复文字与输入入口；MUST NOT 停留在播放中，MUST NOT 自动重试。

#### Scenario: 音频段不可用

- **WHEN** 播放下一段时请求返回 410，`play()` 被拒绝
- **THEN** 面板不再显示「正在说话」，输入入口可用，正文仍在屏上

#### Scenario: 自动播放被拦截

- **WHEN** 浏览器阻止自动播放
- **THEN** 本轮静音收场，文字路径不受影响

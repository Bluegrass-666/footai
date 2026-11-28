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

`audio.ready` 与 `playback.changed` MUST 在登记的事件清单里各有一个真实发射点。`audio.ready` MUST NOT 在回合已取消、会话已结束或音频已作废时发出；`playback.changed` MUST 携带状态与原因类别，MUST NOT 携带正文。

#### Scenario: 已取消回合

- **WHEN** 回合处于 `cancelled`，合成结果随后就绪
- **THEN** 不发 `audio.ready`，事件流中不出现任何音频事件

#### Scenario: 事件可观测

- **WHEN** 一次正常回合完成合成并开始播放
- **THEN** 事件流依次出现 `audio.ready` 与至少一次 `playback.changed`，均可被场景脚本断言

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

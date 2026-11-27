# Spec Delta

## MODIFIED Requirements

### Requirement: 采用 MUST 被记录且本轮不直接发送

用户点击采用后，服务 MUST 记录采用时间并发出采用事件。语音服务 MUST NOT 自行把文字提交给任何问答入口。客户端 MAY 在用户显式发送时，把用户确认或编辑后的文字提交给陪看回合，但 MUST NOT 自动提交，也 MUST NOT 在未采用或已取消时提交。服务端 MUST NOT 保存转写文本。

#### Scenario: 采用终稿

- **WHEN** 用户在 `review` 状态点击采用
- **THEN** 回合记录采用时间并发出采用事件；不产生任何自动问答请求

#### Scenario: 取消后采用

- **WHEN** 回合已取消，客户端仍尝试采用
- **THEN** 服务拒绝并返回 `VOICE_TURN_CANCELLED`

#### Scenario: 50 号接入后

- **WHEN** 问答入口就绪并消费采用结果
- **THEN** 它拿到的是用户确认过的文字，不需要重新识别

#### Scenario: 编辑后手动发送

- **WHEN** 用户采用终稿、在输入框里改了几个字，然后点发送
- **THEN** 陪看回合收到的是用户编辑后的文字，并带有来源语音回合标识

#### Scenario: 采用后不发送

- **WHEN** 用户点击采用后没有点发送就离开页面
- **THEN** 不产生任何陪看回合，服务端也没有保存这段文字

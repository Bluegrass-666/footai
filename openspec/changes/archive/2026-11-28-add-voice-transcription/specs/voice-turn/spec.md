# Spec Delta

## MODIFIED Requirements

### Requirement: 转写候选 MUST 区分最终与不确定

封口后的结果 MUST 标记为 `review`、`uncertain` 或 `failed` 之一。只有 `review` 的结果带可编辑文字；`uncertain` MUST NOT 自动发送、MUST NOT 写入记忆，且用户 MUST 可以重说、编辑或改用文字。识别过程中的临时文字 MUST 单独标记为 `partial`，`partial` MUST NOT 被视为终稿。

#### Scenario: 低可信转写
- **WHEN** 识别结果不确定且用户不做任何确认
- **THEN** 不产生发送动作，也不保存为长期资料

#### Scenario: 编辑期间临时文字到达
- **WHEN** 用户已经开始编辑终稿，又有较旧的临时文字到达
- **THEN** 临时文字被丢弃，不覆盖用户输入

## ADDED Requirements

### Requirement: 临时文字 MUST 只用于显示

`partial` 文字 MUST NOT 触发任何动作：MUST NOT 进入事实核对、MUST NOT 作为问答输入、MUST NOT 保存。界面 MUST 明确标出"仍在整理"。

#### Scenario: 临时文字到达
- **WHEN** 流式识别返回临时文字
- **THEN** 界面显示为未定稿，且不产生任何服务端动作

### Requirement: 采用 MUST 被记录且本轮不直接发送

用户点击采用后，服务 MUST 记录采用时间并发出采用事件。本轮 MUST NOT 把文字提交给问答：文字提问入口属 50 号，尚未存在。未采用、编辑中或已取消的回合 MUST NOT 产生采用记录。

#### Scenario: 采用终稿
- **WHEN** 用户在 `review` 状态点击采用
- **THEN** 回合记录采用时间，并发出采用事件；不产生任何问答请求

#### Scenario: 取消后采用
- **WHEN** 回合已取消，客户端仍尝试采用
- **THEN** 服务拒绝并返回 `VOICE_TURN_CANCELLED`

#### Scenario: 50 号接入后
- **WHEN** 问答入口就绪并消费采用事件
- **THEN** 它拿到的是用户确认过的文字，不需要重新识别

### Requirement: 术语表 MUST 只用于纠错且不得改写用户意图

术语表 MUST 只把识别结果中发音相近的词改正为本场术语。它 MUST NOT 增删句子内容、MUST NOT 把用户没有说的术语插入文本，MUST NOT 因情绪、身份或关系推断改变用词。

#### Scenario: 用户说到旁人姓名
- **WHEN** 用户说出一个不在术语表中的姓名
- **THEN** 该姓名保持识别原样，不被替换成本场球员名

#### Scenario: 纠错误伤
- **WHEN** 纠错把一个正确词改错
- **THEN** 该纠错规则必须能在词表版本记录中回看并回退

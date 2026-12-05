# replay-commentary Specification

## Purpose

定义回放期间的事件解说：什么时候自动开始、每个事件说什么、怎么说才不像复读、出问题时怎么降级、
什么时候停。它让回放从「比分在动」变成「角色跟着比赛说话」，同时不越过事实与剧透边界。

## Requirements

### Requirement: 回放解说不依赖主动提醒开关

回放解说 MUST 由专用开关 `REPLAY_COMMENTARY` 控制（默认 `false`），MUST NOT 依赖
`FEATURE_PROACTIVE_COMPANION` 或会话 `allow_proactive`。授权来源是用户点击「点击回放」这一动作。
开关关闭时 MUST 与当前行为完全一致。

#### Scenario: 开关关闭

- **WHEN** `REPLAY_COMMENTARY=false`
- **THEN** 回放期间不产生任何解说投递

#### Scenario: 开关开启且用户点了回放

- **WHEN** 开关为真，用户点击回放，事件陆续到达
- **THEN** 每个新事件都产出一条解说，无需用户再次操作

### Requirement: 每个新事件 MUST 产出一条与事实一致的解说

解说 MUST 只使用已确认事实（事件类型、球员、助攻、分钟、当前比分）与用户支持侧；
MUST NOT 前瞻或提及尚未发生的事件；对未确认事件 MUST 只说「还在核对」。

#### Scenario: 主队进球

- **WHEN** 已确认的主队进球事件到达
- **THEN** 产出一条喜悦语气的解说，有球员时提及球员

#### Scenario: 客队进球

- **WHEN** 已确认的客队进球事件到达
- **THEN** 产出一条安慰语气的解说，包含「别灰心」「还能追」之类措辞
- **AND** 不虚构后续走势

#### Scenario: 待确认事件

- **WHEN** 事件仍处于待确认
- **THEN** 解说只说还在核对，不下结论

### Requirement: 同一事件的解说 MUST 两次不同

同一事件在两次回放中 MUST NOT 生成同一句话。生成 MUST 使用句式轮换与较高温度，并
MUST NOT 复用固定的开场句式。

#### Scenario: 重复回放

- **WHEN** 同一场回放两次，同一进球事件再次到达
- **THEN** 两次解说文案不同

### Requirement: 模型不可用时 MUST 降级而不是沉默

模型超时或失败时 MUST 使用确定性文案继续播报，仍区分主队/客队与事件类型；
MUST NOT 阻塞事件流。

#### Scenario: 模型超时

- **WHEN** 生成调用超时
- **THEN** 使用确定性文案发出解说
- **AND** 事件与比分照常推进

### Requirement: 解说 MUST 尊重用户的显示与停止选择

仅文字模式下 MUST 只显示不发声；安静、结束本场、删除本场时 MUST 立即停止解说；
终场事件后 10 秒 MUST 停止。

#### Scenario: 仅文字

- **WHEN** 会话处于仅文字模式
- **THEN** 解说只出现在界面上，不合成语音

#### Scenario: 结束本场

- **WHEN** 用户结束本场
- **THEN** 不再产生任何新解说

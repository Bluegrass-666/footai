# Spec Delta

## ADDED Requirements

### Requirement: 合成 MUST 以短句为单位且首段优先

定稿回答内含标点时，服务 MUST 按中文标点（，。！？；）拆成不超过两段；MUST NOT 在没有标点的句子中间硬切，也 MUST NOT 把两段合并成一个语音包。首段 MUST 先请求、先就绪、先发事件；后段的失败 MUST NOT 影响已呈现的首段。

#### Scenario: 两句回答

- **WHEN** 定稿回答是「这场目前一比零，主队领先。」
- **THEN** 拆成「这场目前一比零，」与「主队领先。」两次合成，首段先发 `audio.ready`

#### Scenario: 单句无标点

- **WHEN** 定稿回答没有内部标点
- **THEN** 只合成一段，行为与整句合成一致

#### Scenario: 后段失败

- **WHEN** 首段已播放，后段合成超时
- **THEN** 首段不受影响，后段不发事件，本场按失败计数处理

### Requirement: 段级幂等 MUST 以回合与段序号为键

同一 `turn_id` 与同一段序号的重复请求 MUST 返回同一语音包；不同段序号 MUST 得到不同语音包。音频 MUST 携带段序号与是否最后一段。

#### Scenario: 重复请求同一段

- **WHEN** 同一回合第 1 段连续请求两次
- **THEN** 返回同一个 `speech_id`，不重复合成

#### Scenario: 两段并存

- **WHEN** 同一回合的第 1 段与第 2 段都已合成
- **THEN** 两个语音包互不覆盖，读取各自返回自己的音频

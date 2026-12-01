# Spec Delta

## MODIFIED Requirements

### Requirement: 合成 MUST 有硬超时与队列上限且不无限重试

单次合成 MUST 设有从请求到首段音频就绪的硬超时（默认 3000 毫秒）；超时 MUST 放弃并释放资源，计为一次失败。队列上限 MUST 明确，满载时 MUST 直接返回失败，MUST NOT 排队等待或无限重试。连续失败达三次时，本场 MUST 进入冷却：暂停合成一段时间（默认 30 秒），冷却结束后 MUST 自动恢复尝试；MUST NOT 因失败把整场永久转为无声。

#### Scenario: 合成超时

- **WHEN** 合成在硬超时内没有产出首段音频
- **THEN** 请求返回 `504 speech_timeout`，文字照常可读，不自动重试超过一次

#### Scenario: 队列打满

- **WHEN** 队列已满且新请求到达
- **THEN** 立即返回 `502 speech_failed`，MUST NOT 把请求挂起

#### Scenario: 进入冷却

- **WHEN** 连续三次合成失败
- **THEN** 本场暂停合成 30 秒，期间文字照常，MUST NOT 发新的合成请求

#### Scenario: 冷却结束后恢复

- **WHEN** 冷却期满后又有新的回合请求合成
- **THEN** 服务 MUST 重新尝试合成，MUST NOT 继续保持无声

### Requirement: 合成 MUST 以短句为单位且首段优先

定稿回答内含标点时，服务 MUST 按中文标点（，。！？；）拆成不超过三段；MUST NOT 在没有标点的句子中间硬切，也 MUST NOT 把两段合并成一个语音包。首段 MUST 先请求、先就绪、先发事件；后段的失败 MUST NOT 影响已呈现的首段。

#### Scenario: 两句回答

- **WHEN** 定稿回答是「这场目前一比零，主队领先。」
- **THEN** 拆成「这场目前一比零，」与「主队领先。」两次合成，首段先发 `audio.ready`

#### Scenario: 多个短句

- **WHEN** 定稿回答是「一，二，三。」
- **THEN** 拆成三段分别合成，首段先发 `audio.ready`

#### Scenario: 单句无标点

- **WHEN** 定稿回答没有内部标点
- **THEN** 只合成一段，行为与整句合成一致

#### Scenario: 后段失败

- **WHEN** 首段已播放，后段合成超时
- **THEN** 首段不受影响，后段不发事件，本场按失败计数处理

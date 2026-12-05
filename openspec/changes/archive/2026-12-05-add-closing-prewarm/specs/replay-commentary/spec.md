# Spec Delta

## ADDED Requirements

### Requirement: 终场文案 MUST 在终场前定稿并预热

回放进行到**本场总分钟 − 5** 时，director MUST 定稿终场文案并预热合成音频；同一场
MUST 只预热一次。预热 MUST 使用与终场播放完全相同的文字，否则缓存不得命中。
终场事件到达时 MUST 复用预热文案，MUST NOT 重新生成。

预热 MUST NOT 改动回放节奏、事实或任何播报时序；预热 MUST NOT 对其它事件生效。

#### Scenario: 正常预热

- **WHEN** 回放已进行到本场总分钟的倒数 5 分钟内
- **THEN** 生成终场文案并合成音频
- **AND** 日志记录 match_id 与文案长度

#### Scenario: 终场命中

- **WHEN** 终场事件到达并请求同一段文字
- **THEN** 命中预热缓存，首包在 1 秒内

### Requirement: 预热失败 MUST 回落而不阻塞

模型或合成不可用时，预热 MUST 只记日志，MUST NOT 重试、MUST NOT 阻塞事件；
终场 MUST 回落到现算路径（模型 + 合成），仍能播出。

#### Scenario: 预热失败

- **WHEN** 预热时模型或 TTS 不可用
- **THEN** 终场照常播报，只是重新计算与合成

#### Scenario: 开关关闭

- **WHEN** `REPLAY_CLOSING_PREWARM=false`
- **THEN** 不触发任何预热，行为与现状一致

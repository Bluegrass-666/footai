# Spec Delta

## ADDED Requirements

### Requirement: 本地合成 MUST 由独立引擎进程提供并保持同一合同

`TTS_MODE=local` 时，合成 MUST 通过一个与本服务分离的本地引擎进程完成；引擎 MUST 常驻模型、只接受已定稿文本，MUST NOT 保存文本或音频。合成服务对外的合同（资格校验、3 秒硬超时、内存 120 秒、同一回合幂等、不落盘）MUST 不因模式变化而改变。引擎不可达或超时 MUST 映射为 `speech_failed` / `speech_timeout`，本场 MUST 转无声（L1），文字通路 MUST NOT 受影响。

#### Scenario: 引擎停机

- **WHEN** 引擎进程已停止，合格回合请求合成
- **THEN** 返回 `502 speech_failed`，回合文字照常呈现，前端不出现错误弹窗

#### Scenario: 引擎超时

- **WHEN** 引擎在 3 秒内没有返回音频
- **THEN** 返回 `504 speech_timeout`，不重试超过一次，本场后续不再请求合成

#### Scenario: 引擎重启后恢复

- **WHEN** 引擎重启完成，再次请求合成
- **THEN** 合成正常返回，无需重启合成服务

### Requirement: 音色嵌入 MUST 缓存且失效后自动重建

同一音色同一参考音的嵌入 MUST 在引擎内缓存，第二次起的请求 MUST NOT 重复计算参考音特征。缓存 MUST 只驻内存；引擎重启后 MUST 自动重建，MUST NOT 因为缓存缺失而拒绝合成。

#### Scenario: 连续请求

- **WHEN** 用同一参考音连续合成两句
- **THEN** 第二句 MUST 复用缓存，且音频仍来自同一音色

#### Scenario: 引擎重启

- **WHEN** 引擎重启后第一次请求
- **THEN** 自动重建嵌入并正常返回，不报错

### Requirement: 开声门 MUST 在服务内端到端复测

打开真实声音前 MUST 在合成服务内复测：从 `POST /v1/speech` 到音频可读（HTTP、队列、引擎全链路），10 次连测，p50 MUST ≤ 3000ms；报告 MUST 落 `docs/acceptance/`，含机器、模型、音色来源与 10 次原始耗时。复测未通过 MUST NOT 打开 `text_only=false`，也 MUST NOT 以实验室直调模型的数字代替服务内结果。

回合级的「文字定稿 → `audio.ready`」这一段，因 `text_only` 仍为 `true`、真实会话不产生 `voice_optional`，在本变更内不可达；它 MUST 在「打开声音」那张卡里复测，不得用本变更的数字替代。

#### Scenario: 端到端通过

- **WHEN** 服务内 10 次连测 p50 ≤ 3000ms
- **THEN** 记录报告，作为后续「打开声音」那张卡的输入

#### Scenario: 端到端不通过

- **WHEN** 服务内 p50 > 3000ms
- **THEN** `TTS_MODE` 回退 `stub` 或 `off`，`text_only` 保持 `true`

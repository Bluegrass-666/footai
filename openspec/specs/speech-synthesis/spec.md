# speech-synthesis Specification

## Purpose

定义"把一句已定稿的文字变成一段可播放音频"的合同：谁可以请求、请求里带什么、产物活多久、失败时用户看到什么。它不定义怎么合成，只定义合成前后的边界。

## Requirements

### Requirement: 合成 MUST 只接受合格回合的定稿文本

合成请求 MUST 绑定 `turn_id`、`session_id`、控制版本与事实快照版本。`voice_policy=text_only`、会话已结束、回合已取消或版本不一致时 MUST 返回 `409`，MUST NOT 建立合成任务。合成层 MUST NOT 改写、截断、扩写或调整情感，也 MUST NOT 接受未经门禁的文本。

#### Scenario: 仅文字的会话请求合成

- **WHEN** 会话 `text_only=true`，客户端或上游请求合成
- **THEN** 返回 `409 speech_not_eligible`，不产生任务，不占用合成队列

#### Scenario: 回合在合成前被取消

- **WHEN** 回合已进入 `cancelled` 后收到合成请求
- **THEN** 返回 `409`，`speech_id` 不建立，之后也不得出现任何音频事件

### Requirement: 合成 MUST 有硬超时与队列上限且不无限重试

单次合成 MUST 设有从请求到首段音频就绪的硬超时（默认 12000 毫秒；首声预算 8000 毫秒）；超时 MUST 放弃并释放资源，计为一次失败。队列上限 MUST 明确，满载时 MUST 直接返回失败，MUST NOT 排队等待或无限重试。连续失败达三次时，本场 MUST 进入冷却：暂停合成一段时间（默认 30 秒），冷却结束后 MUST 自动恢复尝试；MUST NOT 因失败把整场永久转为无声。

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

### Requirement: 音频 MUST 只驻内存并有时效，MUST NOT 落盘

合成产物 MUST 只保存在进程内存并带过期时刻（默认 120 秒）；MUST NOT 写入磁盘、对象存储或数据库，MUST NOT 出现在日志中。回合取消、会话结束、控制版本或事实快照版本变化后，音频 MUST 立即作废；读取作废或过期音频 MUST 返回 `410`。

#### Scenario: 过期后读取

- **WHEN** 音频已超过过期时刻再被读取
- **THEN** 返回 `410`，响应不含任何音频字节

#### Scenario: 结束后读取

- **WHEN** 用户已结束本场，再请求该回合音频
- **THEN** 返回 `410`，不返回缓存内容

### Requirement: 同一回合的合成 MUST 幂等

同一 `turn_id` 的重复合成请求 MUST 返回同一个 `speech_id`，MUST NOT 触发第二次合成，MUST NOT 产生第二份音频。

#### Scenario: 重复请求

- **WHEN** 同一 `turn_id` 连续三次请求合成
- **THEN** 三次返回同一 `speech_id`，服务端只有一次合成记录

### Requirement: 合成文本长度 MUST 受表达预算限制

请求 MUST 携带 `max_duration_ms`，由回应计划的句数与字数上限换算。预计时长超限 MUST 放弃合成并返回 `409 speech_too_long`，MUST NOT 截断文本或只合成前半句。

#### Scenario: 超长回答

- **WHEN** 定稿文字换算时长超过 `max_duration_ms`
- **THEN** 返回 `409`，用户只看到文字，不出现半截声音

### Requirement: 桩模式 MUST 产出与文字等长的静音音频

`TTS_MODE=stub` 时，服务 MUST 返回符合时长的静音 PCM，用于门禁与前端联调。桩 MUST 标记为桩（响应与事件带模式标识），MUST NOT 被当成真实合成结果参与听感验收。

#### Scenario: 桩模式实测

- **WHEN** `TTS_MODE=stub` 且合成一次十四个字的回答
- **THEN** 音频时长与字数匹配（±20%），波形为静音，事件标注 `mode=stub`

### Requirement: 本地合成 MUST 由独立引擎进程提供并保持同一合同

`TTS_MODE=local` 时，合成 MUST 通过一个与本服务分离的本地引擎进程完成；引擎 MUST 常驻模型、只接受已定稿文本，MUST NOT 保存文本或音频。合成服务对外的合同（资格校验、12 秒硬超时、内存 120 秒、同一回合幂等、不落盘）MUST 不因模式变化而改变。引擎不可达或超时 MUST 映射为 `speech_failed` / `speech_timeout`，本场 MUST 转无声（L1），文字通路 MUST NOT 受影响。

#### Scenario: 引擎停机

- **WHEN** 引擎进程已停止，合格回合请求合成
- **THEN** 返回 `502 speech_failed`，回合文字照常呈现，前端不出现错误弹窗

#### Scenario: 引擎超时

- **WHEN** 引擎在 12 秒内没有返回音频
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

打开真实声音前 MUST 在合成服务内复测：从 `POST /v1/speech` 到音频可读（HTTP、队列、引擎全链路），10 次连测，p50 MUST ≤ 8000ms（本轮两路语音的演示口径；产品目标仍是 3000ms，正式发布前另行复测）；报告 MUST 落 `docs/acceptance/`，含机器、模型、音色来源与 10 次原始耗时。复测未通过 MUST NOT 打开 `text_only=false`，也 MUST NOT 以实验室直调模型的数字代替服务内结果。

回合级的「文字定稿 → `audio.ready`」这一段，因 `text_only` 仍为 `true`、真实会话不产生 `voice_optional`，在本变更内不可达；它 MUST 在「打开声音」那张卡里复测，不得用本变更的数字替代。

#### Scenario: 端到端通过

- **WHEN** 服务内 10 次连测 p50 ≤ 8000ms
- **THEN** 记录报告，作为后续「打开声音」那张卡的输入

#### Scenario: 端到端不通过

- **WHEN** 服务内 p50 > 8000ms
- **THEN** `TTS_MODE` 回退 `stub` 或 `off`，`text_only` 保持 `true`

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

### Requirement: 段级幂等 MUST 以回合与段序号为键

同一 `turn_id` 与同一段序号的重复请求 MUST 返回同一语音包；不同段序号 MUST 得到不同语音包。音频 MUST 携带段序号与是否最后一段。

#### Scenario: 重复请求同一段

- **WHEN** 同一回合第 1 段连续请求两次
- **THEN** 返回同一个 `speech_id`，不重复合成

#### Scenario: 两段并存

- **WHEN** 同一回合的第 1 段与第 2 段都已合成
- **THEN** 两个语音包互不覆盖，读取各自返回自己的音频

### Requirement: 预热入口 MUST 只合成与缓存

系统 MUST 提供受控预热入口：给定文字与语言，合成音频并放入缓存，MUST NOT 绑定会话或回合，
MUST NOT 返回音频内容。同一文字重复预热 MUST 命中缓存、不再重复合成。

#### Scenario: 预热成功

- **WHEN** 提交一段未缓存的文字
- **THEN** 返回 `202` 并标记已缓存

#### Scenario: 预热过期后的正常请求

- **WHEN** 预热后缓存在保留期内，客户端请求同一文字
- **THEN** 直接命中缓存，不再调用合成引擎

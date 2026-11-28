# Proposal

## Why

整句合成 p50 2450ms，余量只有 550ms，十次里有一次撞上 2.9 秒自检而没有声音。实测短句 9–11 字只需 1.5–1.7 秒，所以把回答按标点拆成短句、先合第一句，可以让首声提前约 0.8 秒，同时降低超时概率。

## What Changes

- companion 把定稿回答按标点拆成最多两段短句，逐段请求合成；每段就绪即发 `audio.ready`（带段序号与是否最后一段）。
- 合成服务支持按「回合 + 段序号」幂等，不再是整回合一个语音包。
- 前端按段排队播放，后一段在前一段播完后立即接上；停止与结束清空队列。
- 媒体资格、取消、不落盘、共享显示拒绝等合同不变。

## Capabilities

### New Capabilities

（无）

### Modified Capabilities

- `speech-synthesis`：合成单位从「整个回合」变为「回合内的一段」，要求首段优先、段间幂等。
- `audio-playback`：要求多段按序播放、不重不漏，停止与结束清空队列。

## Impact

- 代码：`services/companion/internal/httpapi`（拆句与逐段触发）、`services/tts/internal/httpapi`（幂等键含段序号）、`apps/companion_client/lib/ask/*`（播放队列）。
- 契约：`audio.ready` 增加段字段；`/v1/speech` 请求增加段序号；向后兼容为新增可选字段，但语义上语音包粒度改变。
- 风险：句间停顿若处理不好会听出接缝；拆句规则若切在从句中间会改变语义。

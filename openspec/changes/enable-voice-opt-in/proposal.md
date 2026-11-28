# Proposal

## Why

合成链路已就位：分句后浏览器首声 p50 1782ms，超时 0/9，音色授权已由负责人确认（书面待补）。
但 `text_only` 仍是硬锁，用户听不到。本变更把这把锁改成「默认关闭、显式开启、可一键回退」的能力开关。

## What Changes

- 网关新增 `VOICE_CAPABILITY=off|stub|local`，默认 `off`；`off` 时 `text_only=false` 仍返回 `409 capability_unavailable`，与会话读取一律按 `text_only=true` 呈现（失败关闭）。
- 能力开启后，用户可在会话设置里关闭「仅文字」；每次切换推进控制版本，在途音频按既有规则失效。
- 前端增加声音开关，能力关闭时不可见或禁用。
- 共享显示、停止优先、文字先行等既有约束不变。

## Capabilities

### New Capabilities

- `voice-capability`：语音能力的开关语义、默认关闭、失败关闭与回退。

### Modified Capabilities

（无）

## Impact

- 代码：`services/gateway`（能力配置与 `text_only` 判定）、`apps/companion_client`（设置开关）。
- 契约：无新增路径；`409 capability_unavailable` 语义不变，只是触发条件变成能力开关。
- 风险：能力一旦开启，用户可能首次听到声音；回退必须只改一个环境变量。

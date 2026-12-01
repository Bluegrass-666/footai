# Proposal

## Why

MVP 是小范围多人同时使用，但本机（以及 3090 单卡）只支持单路语音：2 路并发复测有声率 65.8%、首声 p95 3859ms。没有准入时，两个人同时开声音会互相抢合成，随机无声；需要把「同一时刻只一个会话出声」变成明确行为。

## What Changes

- `services/tts` 增加部署级语音租约：第一个请求合成的会话持有租约，其他会话在租约有效期内合成请求返回 `409 voice_in_use`，不建任务；同一会话的多段合成正常。
- 租约 15 秒无请求后过期，另一个会话可以接管；用户停止后最多等一个租约窗口即可换人。
- companion 把 `voice_in_use` 视为「本轮没有声音」而不是合成失败：不计失败、不进入冷却，文字照常；发一条 `session.degraded`，原因 `voice_in_use`。
- 用户端在收到该事件时显示一句「另一位正在使用声音，本句只有文字」，不弹窗。
- 不改 `VOICE_CAPABILITY` 默认值，不改合成合同与资格条件。

## Capabilities

### New Capabilities

（无）

### Modified Capabilities

- `audio-playback`: 增加「同一部署同一时刻只允许一个语音会话出声」的要求与场景。

## Impact

- 代码：`services/tts/internal/httpapi`（租约与错误码）、`services/companion/internal/ttsclient`（识别 `voice_in_use`）、`services/companion/internal/httpapi`（不计数、发事件）、`apps/companion_client/lib/ask`（状态行）。
- 契约：`/v1/speech` 新增错误码 `voice_in_use`（内部接口）；不改公开 API。
- 风险：租约只在一个 tts 进程内有效；MVP 单实例可接受，多实例需共享状态；用户停止后换人最多等 15 秒。

# 问题卡：声音开了但合成不可用时，界面什么都不说

- 发现时间：2026-11-30 22:09 CST
- 发现方式：`enable-voice-by-default` 的 2.3 验收（TTS 故意停着）
- 影响对象：开了声音的用户

## 现象

`VOICE_CAPABILITY=local`（声音开着）时，把 tts 服务停掉，从界面发一句「你好」：

1. 文字回复正常到达，页面显示「这条信息还在核对，我先不把它当作结论。」
2. 页面顶部一直挂着「声音已开启；回复到达时会播放。」
3. 没有任何音频（`HTMLMediaElement.play` 一次都没被调用）
4. **也没有任何说明说这轮为什么没有声音**

截图：`docs/acceptance/evidence/CP6-web-20261130/windows-chrome/v23-tts-down.png`（待补）
原始数据：`%TEMP%\cp6-driver\v23.json`

## 根因

- `services/companion/internal/httpapi/run.go` 的 `speak()`：合成失败时只调 `noteSpeechFailure`（计数、三次后进 30 秒冷却）然后 `continue`，**不向客户端发任何事件**。对比：声音被别的会话占用时会 `publishVoiceInUse` 发 `session.degraded`。
- 客户端 `lib/ask/ask_panel.dart`：`reply.ready` 到达后取消除超时计时器，然后一直等 `audio.ready`；等不到也没有兜底文案。

两头都在等对方说话，结果就是静默。

## 为什么是问题

项目的一条失败原则是「依赖不可达时保留文字与状态路径，**不得假装能力可用**」。这里文字路径是好的，但"声音已开启；回复到达时会播放"这句话在合成不可用时变成了假承诺，而且没有任何降级说明。

## 最小修法（两个方向，二选一或都做）

1. **服务端**：`speak()` 在首次合成失败时发布一次 `session.degraded`（`capability: text_only`，`reason: voice_unavailable`），客户端沿用已有的事件处理显示一句话。改动小，但需要确认这个事件不会与"声音被占用"混淆。
2. **客户端**：`reply.ready` 之后加一个 3 秒的等音频窗口，超时仍没有 `audio.ready` 就显示「这轮没有声音，文字在上方。」改动只在客户端，但属于"猜"，不如服务端明确。

倾向 1 + 2 的兜底：服务端说明原因，客户端防止事件丢失时彻底静默。

## 验收情境（修的时候先写）

- **正常**：tts 在跑，开声后提问 → 有声音，无多余提示。
- **合成不可用**：tts 停着，开声后提问 → 文字到达，同时出现一句说明，且不再声称"会播放"。
- **冷却后恢复**：连续三次失败进入冷却，30 秒后 tts 恢复 → 下一次提问有声音，不要求用户重新开声。

## 修复（2026-11-30 22:30）

两头都改，改动都很小：

1. **服务端**（`services/companion/internal/httpapi/run.go`）：`speak()` 在这一轮还没发出任何一段时合成失败，就 `publishSpeechFailed` 一次——发 `session.degraded`，`reason: speech_failed`。后段失败不重复打扰；声音被占用那条路径不变。
2. **客户端**（`apps/companion_client/lib/ask/ask_panel.dart`）：`session.degraded` 的 `speech_failed` / `speech_cooldown` 显示「这轮没有声音，文字在上方。」；另外在 `reply.ready` 之后加 3 秒宽限，等不到 `audio.ready` 也显示同一句，防止事件丢失时彻底静默。

过程中确认的一件事：SSE 订阅建立前发布的事件会被 broker 保留并在订阅时补发（`retainedEvents`），所以服务端事件不会丢；真正让人误判的是我第一版验收脚本的过滤词写漏了。

## 验收结果

| 情境 | 结果 | 证据 |
|---|---|---|
| tts 停着、开声提问 | 1 秒内出现「这轮没有声音，文字在上方。」，`play` 调用 0 次，文字回复在 | `evidence/.../v23-tts-down-after-fix.json`、`v23-after-fix.png` |
| tts 正常、开声提问 | 不出现那句提示，`play` 调用 2 次（两段） | `v23-tts-up.json`、`v23-tts-up.png` |
| 连续三次失败进冷却 | 由 `announcement`/widget 测试与既有冷却用例覆盖，未单独重跑 | — |

单测：`go test ./internal/httpapi/` 通过；`flutter test` 183 条通过（新增 3 条：宽限超时、服务端事件、没开声不出提示）。

## 现状

已修。`enable-voice-by-default` 2.3 可勾选。

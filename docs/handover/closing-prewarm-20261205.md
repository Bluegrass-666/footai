# 终场结语预热交付（2026-12-05）

变更：`openspec/changes/add-closing-prewarm`。

## 用户结果

回放进行到本场总分钟的倒数 5 分钟时，后台先写好终场那句话并合成好语音；
终场那一刻直接命中缓存出声，不再等 8–9 秒。预热失败时照常播（回到现算）。

## 实现要点

- 触发在 **director**：每 5 秒轮询 facts 的只读回放状态，`elapsed ≥ duration − 5` 时预热一次，
  同一 `replay_id` 只做一次。
- 终场文案由 director 生成并**存进会话状态**，终场事件到达时直接复用同一字符串——
  这是缓存能命中的前提。
- TTS 新增 `POST /v1/speech/warm`：只合成与缓存，不绑定会话、不返回音频；
  `/v1/speech` 在合成前按「语言+文字」查缓存，命中直接复用（仍受两路语音租约约束）。
- 音频保留期可配置：`TTS_AUDIO_TTL_SECONDS=720`（12 分钟），覆盖 5 分钟预热窗口。
- 开关 `REPLAY_CLOSING_PREWARM`（默认关闭）；预热失败只记日志，不重试。

## 验证

| 项 | 结果 |
|---|---|
| `go test ./packages/gokit/... ./services/tts/... ./services/director/... ./services/facts/... ./services/gateway/...` | 全绿 |
| 契约检查 | 25/0（2.20.0） |
| staging 预热日志 | `closing_prewarm.ready copy_len=53` |
| 终场文案 | 与预热一致：「终场哨响，主队以四球优势拿下比赛…」 |
| 缓存命中 | 同文字再请求 202，**4ms**（未合成）；日志 `speech.warm_hit chars=53` |

## 已知偏差

- 若触发后仍进球（如 90' 绝杀），预热文案与终场比分不符：终场仍按预热文案播报，
  比分以事实域为准；重播会重新预热。
- 预热是优化：缓存被挤掉或 TTS 忙时，终场回到 8–9 秒现算。

## 回退

把 `REPLAY_CLOSING_PREWARM` 置回 `false` 并重启 director；TTS 缓存与预热入口保留无副作用。

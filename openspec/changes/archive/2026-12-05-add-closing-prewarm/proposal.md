# Proposal

## Why

终场结语现在要「模型 1.5s + 合成 7–9s」才出声。终场比分在脚本里已知、文案也可以提前定稿，
完全可以在终场前把语音准备好，让终场那一刻几乎立刻出声。

## What Changes

- **由 director 在最后 5 分钟触发预热**：它通过已有的只读状态接口拿到 `elapsed_minutes` 与
  `duration_minutes`，当 `elapsed ≥ duration − 5` 时预热一次。窗口约 5 分钟，
  比 120 秒缓存 TTL 长，因此音频缓存 TTL 提到 12 分钟（可配置）。
- **终场文案由 director 自己生成并复用**：预热时生成终场那句话并存进本会话状态，
  终场事件到达时直接用这句，不再调模型——只有这样才能保证与预热语音是同一段文字。
- 预热做两件事：**生成终场文案**（沿用现有终场提示词，按已知比分定稿）＋ **调用 TTS 预热合成**。
- 终场时客户端用同一段文字请求，命中缓存直接播放。
- 新增受控预热入口 `POST /v1/speech/warm`（TTS），只合成并缓存，不绑定会话、不返回音频。
- director 需要 `REPLAY_ADMIN_TOKEN` 读取回放状态（同机只读调用）。
- 新增开关 `REPLAY_CLOSING_PREWARM`（默认 `false`）；关闭时行为与现在完全一致。
- 预热失败只记日志：终场回到现算路径（模型 + 合成，约 8–9 秒），不重试、不阻塞事件。

## Capabilities

### New Capabilities

（无）

### Modified Capabilities

- `replay-commentary`: 终场文案 MUST 在终场前定稿并预热；预热失败 MUST 回落现算。
- `speech-synthesis`: 增加受控预热入口，只合成与缓存，不绑定会话。

## Impact

- `services/director`：轮询回放状态，最后 5 分钟触发预热；终场复用预热文案。
- `services/companion`：复用解说生成产出终场文案（已是现成路径）。
- `services/tts`：新增 `/v1/speech/warm`；音频缓存 TTL 可配置（默认 12 分钟，演示用）。
- `packages/contracts/openapi/openapi.yaml`：新增路径，版本 `2.19.0` → `2.20.0`。
- `packages/gokit/config`：新增 `REPLAY_CLOSING_PREWARM`。
- `docs/handover`：验收与回退。

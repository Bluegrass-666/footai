# Proposal

## Why

CP2 归档后，陪看回合只有文字：方案 §7 要求的"语音是可选呈现、说停立刻静音"没有任何实现，`text_only` 恒为 `true`。本机实测首声要 6 秒，远未达到 3 秒预算，所以这一轮不接真声音，而是先把合成合同、播放资格与取消链路用桩焊死——延迟达标与否只决定最后一步是否打开，不影响合同本身。

## What Changes

- 新增 `services/tts`（8087），`TTS_MODE=off|stub|local`；本变更只实现 `stub`（按字数生成静音 PCM）。
- 新增合成接口 `POST /v1/speech` 与音频读取 `GET /v1/speech/{id}/audio`；音频只驻内存 120 秒，不落盘。
- 新增事件 `audio.ready`、`playback.changed`（契约事件由 27 个增至 29 个）。
- director 新增播放状态机（`idle/armed/playing/stopped/ended/blocked`）与状态迁移入口。
- 前端新增单实例音频播放器与声音开关；停止、静音、切走窗口、共享显示时不出声。
- `text_only` 保持 `true`；本变更 MUST NOT 打开真声音，`false` 仍返回 `409 capability_unavailable`。
- 不引入 WebSocket；事件仍走回合 SSE。

## Capabilities

### New Capabilities

- `speech-synthesis`：合成请求合同、桩实现、时效与不落盘约束。
- `audio-playback`：播放资格的四个核对时点、director 播放状态机、取消与降级。

### Modified Capabilities

- `shared-display`：把音频资源纳入"共享显示下必须拒绝的私人资源"。

## Impact

- 代码：新增 `services/tts`；改 `services/companion/internal/httpapi`、`services/director/internal/playback`、`apps/companion_client/lib/ask/*`；新增 `scripts/companion-tts-scenario.ps1`；`scripts/acceptance.ps1` 的 CP3 段。
- 契约：`packages/contracts/openapi/openapi.yaml`（升次版本，新增两条路径）、`events.md`（两个事件）、`domain/glossary.md`（语音包、播放资格、播放状态）。
- 依赖与数据：无新表、无迁移；音频只在内存；`FEATURE_*` 默认值不变。
- 风险：合成服务会占用显存；本变更用桩，不加载任何模型。

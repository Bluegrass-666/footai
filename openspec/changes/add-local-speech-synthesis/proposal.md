# Proposal

## Why

开声门已经用 `Fun-CosyVoice3-0.5B` 过线：本机 10 次连测 p50 2.35–2.49 秒，预算 3 秒；听感受理人结论「还不错」。但 `services/tts` 只有静音桩，`TTS_MODE=local` 会直接拒绝启动，所以这条链路还不能真正出声。本变更把真合成接进服务，同时守住 `text_only` 不动。

## What Changes

- `services/tts` 增加本地合成：`TTS_MODE=local` 合法化，通过独立引擎进程（HTTP）取音频；引擎不可用时按 L1 降级，文字不受影响。
- 新增本地引擎进程（Python，仓库内 `services/tts/engine/`）：模型常驻、音色嵌入缓存、单次合成硬超时。
- 引擎健康并入 `/readyz` 的 `model` 检查；`off` / `stub` / `local` 三种模式语义与默认值不变。
- 首声门改为服务内端到端复测（HTTP + 队列），报告落 `docs/acceptance/`。
- `text_only` 保持 `true`，`false` 仍返回 `409`。打开声音是另一张卡，本变更不做。

## Capabilities

### New Capabilities

（无）

### Modified Capabilities

- `speech-synthesis`：本地合成由独立引擎提供，引擎不可用时降级；音色嵌入必须缓存；开声门须在服务内复测。

## Impact

- 代码：`services/tts/internal/synth`（local 实现）、`services/tts/engine/`（新 Python 进程）、`services/tts/cmd/tts`（模式与健康）、`.env.example`。
- 契约：无新增路径、无事件变化；错误码沿用 `speech_timeout` / `speech_failed`。
- 依赖与数据：引擎需要 Python 环境与 cu128 版 torch；音频仍只驻内存 120 秒，不落盘。
- 风险：引擎是新的运行时依赖；本机 8G 显存下模型常驻会挤占资源，需要实测。

# Proposal

## Why

`CTRL-TEXT-001` 断言"语音能力不存在时，关闭仅文字必须被拒绝"。但评测运行器没有固定 `VOICE_CAPABILITY`，被测进程继承本机默认值；2026-11-30 起默认已是 `local`，于是这条用例测到的不是"能力不存在"，而是"能力存在"，期望 409 却拿到 200。用例本身没错，错在运行环境没有把前置条件钉死。这条失败目前是 D7 放行门唯一的红灯。

## What Changes

- `scripts/run-evals.ps1` 在启动被测进程前保存并设置 `VOICE_CAPABILITY=off`，进程启动后恢复调用方环境；与现有 `FEATURE_*`、`COMPANION_LLM_MODE` 的处理方式一致。
- 在 `eval-golden-set` 增加一条要求：评测运行 MUST 显式固定用例断言依赖的能力与开关，MUST NOT 依赖本机或代码默认值；运行结束 MUST 恢复调用方环境。
- **不改**用例断言（`CTRL-TEXT-001` 仍是 409 `capability_unavailable`），**不改**产品默认值（语音仍默认 `local`），**不改**服务代码。

## Capabilities

### New Capabilities

无。

### Modified Capabilities

- `eval-golden-set`: 新增"评测运行 MUST 固定影响断言的能力开关"的要求与场景。

## Impact

- `scripts/run-evals.ps1`：新增一个环境变量的保存、设置与恢复。
- 只影响评测进程；不影响用户端、服务默认值或其它阶段。
- 评测集将不再覆盖"语音能力开启时关闭仅文字返回 200"的路径；该路径由 CP3/CP6 的语音场景覆盖，评测层如需覆盖应新立用例，不在本次夹带。

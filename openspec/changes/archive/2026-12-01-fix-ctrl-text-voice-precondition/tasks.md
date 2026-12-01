# Tasks

## 1. 运行器固定声音能力

- [x] 1.1 在 `scripts/run-evals.ps1` 的开关段保存 `VOICE_CAPABILITY`，启动被测进程前设为 `off`，四个进程启动后恢复原值（未设置时删除）。验证：`pwsh scripts/run-evals.ps1` 退出 0，`CTRL-TEXT-001` 通过；运行前后在 shell 中打印 `$env:VOICE_CAPABILITY` 一致。

## 2. 集成验证与交接

- [x] 2.1 重跑 `pwsh scripts/acceptance.ps1 -Stage D7 -ProductDocsRoot product/docs`，确认 15 项全部通过。验证：报告"通过 15 / 失败 0"，结论为通过。
- [x] 2.2 在 `docs/handover/fix-ctrl-text-voice-precondition.md` 记录：固定值为 `off`、恢复方式、评测层不再覆盖"语音开启时关闭仅文字"的路径（由 CP3/CP6 覆盖）、回退方法。验证：交接记录含上述四项。

## Workflow follow-up

- 按项目评审要求完成审阅后，`openspec archive fix-ctrl-text-voice-precondition` 同步主规格。
- 归档后确认 `openspec/specs/eval-golden-set` 已包含"固定能力开关"要求。

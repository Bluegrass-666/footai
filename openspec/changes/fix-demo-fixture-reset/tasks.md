# Tasks

## 1. 共享重置函数

- [x] 1.1 在 `scripts/lib-schedule-scenario.ps1` 新增 `Reset-DemoMatchToWaiting`：`APP_ENV` 已设置且非 `local` 时抛错；清理 `demo-001` 的冲突成员、冲突簇、账本与快照，再写入 `version=1, state=waiting` 的快照。验证：`pwsh -NoProfile -Command ". ./scripts/lib-schedule-scenario.ps1; Get-Command Reset-DemoMatchToWaiting"` 能找到函数，且脚本文件通过 `pwsh -NoProfile -File` 解析检查（dot-source 无语法错误）。

## 2. 两个场景自重置

- [x] 2.1 改造 `scripts/scenario-observation-isolation.ps1`：顶部 dot-source 共享库，在本地 `Invoke-Sql` 定义之后、启动 facts/gateway 之前调用 `Reset-DemoMatchToWaiting`。验证：在 `demo-001` 已是 `confirmed` 的残留状态下连续运行两次，两次都 12/12 通过。
- [x] 2.2 改造 `scripts/scenario-fact-correction.ps1`：同样 dot-source 并在启动 facts 前重置。验证：连续运行两次，两次都 9/9 通过且不再出现 `state=confirmed` 失败。

## 3. 集成验证

- [x] 3.1 重跑 `pwsh scripts/acceptance.ps1 -Stage D7`：确认 `scenario-observation-isolation` 与 `scenario-fact-correction` 由失败转为通过；`run-evals` 的 `CTRL-TEXT-001` 仍失败属预期（另一单），报告如实记录。验证：D7 报告中只剩 run-evals 一项失败。
- [x] 3.2 在 `docs/handover/fix-demo-fixture-reset.md` 记录：重置范围、`APP_ENV` 守卫、D7 剩余阻断项与回退方法。验证：交接记录含"重置只作用于 demo-001"和"run-evals 仍阻断"两项。

## Workflow follow-up

- 按项目评审要求完成审阅后，`openspec archive fix-demo-fixture-reset` 同步主规格。
- 归档后确认 `openspec/specs/stage-acceptance` 已包含"场景自行重置"要求。

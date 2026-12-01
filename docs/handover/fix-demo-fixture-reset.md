# fix-demo-fixture-reset 验收交接

- 日期：2026-12-01
- 分支：`spec/security-drills`
- 变更：`openspec/changes/fix-demo-fixture-reset/`

## 问题与根因

`demo-001` 的快照与账本跨运行保留：任何一次发布事实的场景跑完后，快照从 `waiting` 变成 `confirmed`。`scenario-observation-isolation.ps1` 与 `scenario-fact-correction.ps1` 假定它仍是 `waiting`，因此第二次运行必失败，D7 不可重复。

## 修复范围

- `scripts/lib-schedule-scenario.ps1` 新增 `Reset-DemoMatchToWaiting`：清理 `demo-001` 的冲突成员、冲突簇、事实账本与快照，再写入 `version=1, state=waiting` 的种子快照。
- 两个场景在启动服务前调用该函数；重置只作用于 `demo-001`，不碰用户会话、观察或其它场次。
- `APP_ENV` 已设置且非 `local` 时拒绝执行并抛错；`.env.local` 当前为 `APP_ENV=local`。

## 验证记录

| 检查 | 结果 |
|---|---|
| `scenario-observation-isolation.ps1` 连续两次 | 12/12、12/12 |
| `scenario-fact-correction.ps1` 连续两次 | 9/9、9/9 |
| `acceptance.ps1 -Stage D7` | 14 通过 / 1 失败 |

## 剩余阻断

本单完成后 D7 仍被 `run-evals.ps1` 的 `CTRL-TEXT-001` 阻断（用例期望语音能力关闭，默认值已是 `local`）。该问题由 `fix-ctrl-text-voice-precondition` 修复；两单合并后 D7 为 15/15。

## 回退方法

还原以下三个文件即可：

- `scripts/lib-schedule-scenario.ps1`
- `scripts/scenario-observation-isolation.ps1`
- `scripts/scenario-fact-correction.ps1`

回退后两个场景在残留 `confirmed` 状态下会重新失败；产品行为不受影响。

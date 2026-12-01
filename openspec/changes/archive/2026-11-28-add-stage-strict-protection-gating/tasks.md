# Tasks

## 1. 状态推导补两个输入

- [x] 1.1 `stage.Control` 增加 `SpoilerStrict` 与 `UserObserved`；`DeriveState` 优先级改为：结束 → 严格保护 → 安静/仅文字/低动态/隐藏 → 用户观察或输入 → 待确认/冲突/未知 → 基线；验证：表驱动单测覆盖两条新规则与优先级
- [x] 1.2 `store.sessionRow` 增 `SpoilerMode`，查询补 `spoiler_mode` 列；验证：单测或场景读到的档位与会话行一致
- [x] 1.3 `http` 用既有 `source.LatestObservationAt` 判断观察窗口（60 秒），超时或不可达按"无观察"处理；验证：单测覆盖窗口内/外与错误
- [x] 1.4 严格保护下即使事实已确认也不产生动作；验证：单测 + st21

## 2. 场景与门禁

- [x] 2.1 `stage-scenario.ps1` 增 `st21`（严格保护 → `quiet`）、`st22`（用户观察 → `user_turn`）；验证：两条返回 0
- [x] 2.2 回归：`-Stage CP5b`、`-Stage CP5d` 仍全绿；验证：两份报告通过
- [x] 2.3 在 `docs/acceptance/CP5-redteam-20261128.md` 的 §3 补一句：V1–V10 之外新增 st21/st22，覆盖 52 §1.4 第 3 条与 §11.3 第 3 条的严格保护与用户观察分支；验证：报告含该说明
- [x] 2.4 写 `docs/handover/CP5a-gating.md`（或并入 CP5d 交接卡）：改动、命令结果、风险、回退；验证：五段齐全

## Workflow follow-up

- 归档前跑 `openspec validate --change add-stage-strict-protection-gating`，再用 `/opsx:archive` 把 delta 并入 `openspec/specs/stage-state/spec.md`。
- 归档提交命名示例：「切到严格保护，角色就安静下来」。
- 完成后 52 代码侧只剩「放大文字」一项，已决定并入 53 号。

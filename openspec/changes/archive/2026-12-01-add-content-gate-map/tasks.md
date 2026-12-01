# Tasks

## 1. 三条审议提示词

- [x] 1.1 在 `packages/prompts` 新增 `05-safety-turn-adjudicator.md`、`06-operator-config-review.md`、`07-incident-response-summary.md`，正文取自 58 号 §9.1–§9.3，文件头写明版本、用途与"未接入运行时"。验证：三个文件存在，且各自包含 §9 要求的输出字段。
- [x] 1.2 更新 `packages/prompts/README.md` 的索引与版本说明，明确这些提示词是审议材料、改动需决策记录。验证：README 列出三个新文件；`grep` 能同时在 README 与文件中找到"未接入运行时"。

## 2. 五位置对照表

- [x] 2.1 在 58 号施工设计新增**附录 D：五位置门对照表**，每个位置写代码入口、已有检查、缺口编号；入口必须指向真实文件与函数（如 `gate.Evaluate`、`plan.Build`、director stage、tts 取消）。验证：表内路径与函数名在仓库中存在。
- [x] 2.2 在同一附录增加缺口登记：编号、位置、用户后果、当前缓解、去向（W7 或新单）；没有去向的必须写"不适用"并说明理由。验证：每条缺口都有去向列且非空。

## 3. 交接与验证

- [x] 3.1 在 `docs/handover/W4.md` 记录：对照表位置、三个提示词"未接线"的边界、缺口清单与去向。验证：交接记录含这三项。
- [x] 3.2 运行 `pwsh scripts/check-contracts.ps1` 与 `openspec validate add-content-gate-map --strict`。验证：契约检查 25/25；变更校验通过（本单为纯文档，`skip_specs: true`）。

## Workflow follow-up

- 按项目评审要求完成审阅后，`openspec archive add-content-gate-map`（纯文档变更，不产生主规格改动）。
- 归档后确认变更目录已移入 `openspec/changes/archive/`。

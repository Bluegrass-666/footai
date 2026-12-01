# Tasks

## 1. 事件响应手册

- [x] 1.1 新建 `operations/runbooks/incident-response.md`：固定响应顺序、INC1–INC4 动作表、七类事件的第一步/第二步/用户说明原则、A→INC 参考对照、恢复纪律、危机渠道"未配置"说明。验证：四级齐全；七类事件各有两步；对照表标注"不是 1:1"。
- [x] 1.2 新建 `operations/runbooks/postmortem-template.md`：以用户后果开头的复盘问题，明确禁止粘贴对话、身份与音频内容，不以留存或归责为产物。验证：模板含 58 号 §8.5 的六类问题与"不含用户内容"约束。

## 2. 索引修正

- [x] 2.1 更新 `operations/runbooks/README.md`：把 `local-dev.md`、`degrade-checklist.md` 标为"未实现"并写负责人角色与下一步；索引两份新手册。验证：索引中出现的每个文件名要么存在于目录，要么显式标"未实现"。

## 3. 交接与验证

- [x] 3.1 在 `docs/handover/W8.md` 记录：手册位置、A→INC 对照的非 1:1、危机渠道缺口、回退方法。验证：交接记录含上述四项。
- [x] 3.2 运行 `pwsh scripts/check-contracts.ps1` 与 `openspec validate add-incident-response-runbook --strict`。验证：契约检查 25/25；变更校验通过。

## Workflow follow-up

- 按项目评审要求完成审阅后，`openspec archive add-incident-response-runbook` 同步主规格。
- 归档后确认 `openspec/specs/incident-response` 已包含全部要求。

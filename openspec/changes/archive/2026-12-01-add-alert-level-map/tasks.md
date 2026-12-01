# Tasks

## 1. 告警映射文档

- [x] 1.1 新建 `operations/data-governance/alerts.md`：A0–A4 每级写触发信号、自动收缩、人工动作、用户端原则与恢复证据；指标到级别的候选映射使用六项既有指标，所有阈值标注"候选、待验证"；数据缺失记"无数据"。验证：每级五件事齐全；六项指标各出现一次；文档中没有把阈值写成门禁的句子。
- [x] 1.2 在 `operations/data-governance/README.md` 增加一行指向 `alerts.md`，并保留指标口径不变。验证：README 有指向；六项指标名称与 `scripts/relationship-metrics.ps1` 的输出一致。

## 2. 交接与验证

- [x] 2.1 在 `docs/handover/W6.md` 记录：映射位置、阈值状态（候选/待验证）、A4 不由指标触发的边界、回退方法。验证：交接记录含上述四项。
- [x] 2.2 运行 `pwsh scripts/check-contracts.ps1` 与 `openspec validate add-alert-level-map --strict`。验证：契约检查 25/25；变更校验通过。

## Workflow follow-up

- 按项目评审要求完成审阅后，`openspec archive add-alert-level-map` 同步主规格。
- 归档后确认 `openspec/specs/alert-response` 已包含全部要求。

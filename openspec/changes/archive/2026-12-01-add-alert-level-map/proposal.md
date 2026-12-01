# Proposal

## Why

58 号 §6 定义了 A0–A4 告警级别与对应的收缩动作，仓库也有六项运行指标，但两者之间没有一张映射表：指标变差时该收缩到什么程度、谁来判断、恢复需要什么证据，都只存在于原文里。没有平台、没有告警路由的现状下，最容易发生的不是"告警太多"，而是"指标变差却没有人知道该做什么"。

## What Changes

- 新建 `operations/data-governance/alerts.md`：A0–A4 到六项指标的映射，每级写触发信号、自动收缩、人工动作、用户可见说明与恢复证据。
- 阈值给**候选值并标注"待验证"**，不写死、不接门禁；数据缺失时记"无数据"，不告警、不推算。
- 只复用既有六项指标，不新增指标口径、不改 `relationship-metrics.ps1` 的计算。
- `operations/data-governance/README.md` 增加一行指向新文档。
- 在 `alert-response` 增加主规格：告警必须绑定用户承诺与收缩动作，阈值不得被当作门禁。
- 不改服务代码、契约、迁移或 `FEATURE_*`。

## Capabilities

### New Capabilities

- `alert-response`: 告警级别与收缩动作的绑定、阈值假设的边界、恢复证据要求。

### Modified Capabilities

无。

## Impact

- `operations/data-governance/alerts.md`（新建）与 `README.md`（加指向）。
- `docs/handover/W6.md`：记录映射位置、阈值状态与回退。
- 不影响运行时、指标计算或验收门禁。

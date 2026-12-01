# Tasks

## 1. 威胁登记表

- [x] 1.1 新建 `operations/data-governance/threat-register.md`：按能力行登记（约 20 行），每行八列齐全；失败方式写用户可见结果，安全态写默认退到哪、还能做什么。验证：每行八列非空；安全态不含"降级/报错"这类空泛词。
- [x] 1.2 在表中加入缺口状态说明：58 号 A–I 的关闭来源与仍开放项（H、I），以及 W4 的 G1–G4 状态；同一问题只用一个编号。验证：A/B/C/D/E/F/G 均标注关闭来源；H、I、G1、G3、G4 标注去向。

## 2. 交接与验证

- [x] 2.1 在 `docs/handover/W1.md` 记录：登记范围与粒度、缺口状态、只做文档不做自动检查的边界、回退方法。验证：交接记录含上述四项。
- [x] 2.2 运行 `pwsh scripts/check-contracts.ps1` 与 `openspec validate add-threat-register --strict`。验证：契约检查 25/25；变更校验通过。

## Workflow follow-up

- 按项目评审要求完成审阅后，`openspec archive add-threat-register` 同步主规格。
- 归档后确认 `openspec/specs/threat-register` 已包含全部要求。

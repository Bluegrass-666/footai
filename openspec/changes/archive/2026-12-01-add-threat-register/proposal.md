# Proposal

## Why

58 号 §2 从"用户会失去什么"出发定义了八类资产与七类威胁，但仓库里没有一张按能力展开的登记表。安全盘点、缺口编号、演练覆盖分散在施工设计、交接与测试里；新成员或新能力无法回答"它会伤到谁、失败后该退到哪、证据在哪"。W1 要补的正是这张表。

## What Changes

- 新建 `operations/data-governance/threat-register.md`：按**能力/主要动作**分行（约 20 行），每行写资产、威胁主体、失败方式、首选安全态、现有检查、缺口编号与负责人角色。
- 缺口列分别回指 58 号 §2.4 的 A–I（已关闭/未关闭）与 W4 附录 D 的 G1–G4，不新造编号。
- 只做文档：不加结构检查脚本、不改服务、不改门禁；登记由评审确认。
- 在 `threat-register` 增加主规格：每个已交付能力必须有登记行，失败安全态必须具体到用户可见结果。

## Capabilities

### New Capabilities

- `threat-register`: 能力级威胁登记的最小字段、缺口回指与失败安全态要求。

### Modified Capabilities

无。

## Impact

- `operations/data-governance/threat-register.md`（新建）。
- `docs/handover/W1.md`：登记范围、缺口状态与回退。
- 不影响运行时、验收门禁或指标。

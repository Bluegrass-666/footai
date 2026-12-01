# Proposal

## Why

58 号 §4.1 要求生成安全在输入、规划、输出、呈现、复核五个位置分别设门，但实现散落在 companion 的 `gate`/`plan`/`repair`、director 的呈现链和 guardrail/redteam 场景里，没有任何一处能回答"哪一格是空的"。同时，58 号 §9 的三条提示词（安全回合裁决、运营配置审查、事件响应摘要）在 `packages/prompts` 中没有对应文件，只有四张规则卡。W4 要做的是把五位置对照落成一张可审阅的表，并把缺失的提示词补成审议材料。

## What Changes

- 在 58 号施工设计新增**附录 D：五位置门对照表**，每个位置写：现有代码入口、已有检查、缺口编号与去向。
- 在 `packages/prompts` 新增三条审议提示词（05 安全回合裁决、06 运营配置审查、07 事件响应摘要），并在 README 登记版本与用途；**不接入运行时**。
- 对照中发现的缺口只登记，不改护栏代码、不改阈值、不接语义模型。
- 本变更不改变任何服务行为，因此按纯文档变更处理（`skip_specs: true`）。

## Capabilities

### New Capabilities

无。

### Modified Capabilities

无（纯文档与审议材料；运行时行为不变）。

## Impact

- `product/docs/5.AI Coding工程实践/58-安全、隐私、可观测性与故障演练-施工设计.md`：新增附录 D 与缺口登记。
- `packages/prompts/`：新增三个文件与 README 索引。
- `docs/handover/W4.md`：记录对照位置与"提示词未接线"的边界。
- 不改服务、契约、迁移或 `FEATURE_*`。

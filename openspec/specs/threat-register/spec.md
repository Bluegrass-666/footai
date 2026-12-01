# threat-register Specification

## Purpose
把"每个能力会伤到谁、失败后退到哪、证据在哪"固定成一张可审阅的登记表，使威胁建模从原文与记忆变成随能力变更更新的工程工件。

## Requirements

### Requirement: 每个已交付能力 MUST 有登记行

按能力或主要动作，每个已交付能力 MUST 在 `operations/data-governance/threat-register.md` 有一行；每行 MUST 包含：能力、资产、威胁主体、失败方式、首选安全态、现有检查、缺口编号、负责人角色。缺任一列 MUST 视为不合格。

#### Scenario: 新能力未登记

- **WHEN** 某个已交付能力在表中找不到行
- **THEN** 评审退回，不进入下一阶段

#### Scenario: 字段缺失

- **WHEN** 某行缺少"首选安全态"或负责人角色
- **THEN** 该行不合格，必须补齐

### Requirement: 失败安全态 MUST 具体到用户可见结果

首选安全态 MUST 描述失败后系统默认退到哪、用户还能做什么，MUST NOT 只写"降级"或"报错"。无法给出安全态的能力 MUST 在评审中停下，不得先合入。

#### Scenario: 空泛安全态

- **WHEN** 某行只写"降级处理"
- **THEN** 视为未回答，必须改成具体状态（如"仅文字、可结束"）

### Requirement: 缺口 MUST 可回指且不新造编号

缺口列 MUST 回指既有编号（58 号 §2.4 的 A–I 或 W4 附录 D 的 G1–G4）；已关闭的 MUST 标注关闭来源（变更编号或阶段），未关闭的 MUST 保留并写明去向。MUST NOT 为同一问题新造第二个编号。

#### Scenario: 重复编号

- **WHEN** 同一缺口在表中出现两个不同编号
- **THEN** 评审要求合并回原编号

#### Scenario: 已关闭缺口

- **WHEN** 某缺口已由变更或阶段关闭
- **THEN** 行内标注关闭来源，而不是删除该缺口

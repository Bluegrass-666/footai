# domain-glossary Specification

## Purpose

定义项目契约级术语的登记范围、三处一致性与变更纪律，使产品文档、工作区词汇与契约文件对同一对象使用同一名称，避免实现、文案与任务各自发明同义词。

## Requirements

### Requirement: 契约术语登记 MUST 覆盖必需术语集

项目 SHALL 维护 `packages/contracts/domain/glossary.md` 作为契约级术语登记，至少包含 22 条术语；每条 MUST 记录所属域、契约含义与"不是什么"，缺少任一列的条目 MUST 视为不合格。

#### Scenario: 缺少一条术语

- **WHEN** 登记中缺少「授权」等任一必需术语
- **THEN** 契约检查返回非零退出码，并列出缺失术语名

#### Scenario: 术语缺少否定边界

- **WHEN** 某术语行少于四列，或没有"不是什么"
- **THEN** 契约检查失败，并指出该术语

### Requirement: 术语 SHALL 在三处同批一致

新增或修订术语时，「附录A」「CONTEXT.md」「glossary.md」MUST 同批更新，并使用同一中文名与契约键；「共同瞬间」MUST 仅作为「共同记录」的别名出现，契约键 MUST 为 `shared_record`；「关系阶段」MUST 仅作为「关系状态」的废弃别名出现，契约键 MUST 为 `relationship_state`；「记忆对象」MUST 以契约键 `memory_object` 登记。

#### Scenario: 三处齐全

- **WHEN** D1 的七条术语在三个文件均可被解析到
- **THEN** 阶段门禁报告"三处齐全"，该项通过

#### Scenario: 一处缺失

- **WHEN** 附录A、CONTEXT.md 或 glossary.md 任一缺少某条 D1 术语
- **THEN** 阶段门禁失败，并指出文件与术语名

#### Scenario: 旧名复活

- **WHEN** 主名改回「共同瞬间」，或契约键仍为 `memory_item`
- **THEN** 契约检查失败

#### Scenario: 关系术语旧名复活

- **WHEN** `CONTEXT.md` 或 `glossary.md` 把「关系阶段」用作主名，或契约键写成 `relationship_stage`
- **THEN** 契约检查失败，并指出应以「关系状态 / `relationship_state`」为主名

#### Scenario: 记忆对象未登记

- **WHEN** 系统出现用户可保存的记忆对象，但 `glossary.md` 未登记「记忆对象 / `memory_object`」
- **THEN** 契约检查返回非零，并列出缺失术语

### Requirement: 术语变更 SHALL 留下决策记录

改变术语拥有者、删除范围或可见性档位的变更 MUST 按 L3 处理，并 MUST 在 `research/decisions/` 留下决策记录；阶段门禁 MUST 校验本阶段要求的决策文件存在。

#### Scenario: 决策缺失

- **WHEN** D1 要求的 DEC 文件不存在
- **THEN** 阶段门禁失败，并列出缺失文件

#### Scenario: 变更未说明影响

- **WHEN** 决策记录未写明对用户控制、事实、资料或无障碍路径的影响
- **THEN** 评审退回，不进入门禁

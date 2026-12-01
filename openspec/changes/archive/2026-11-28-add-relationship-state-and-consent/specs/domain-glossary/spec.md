# Spec Delta

## MODIFIED Requirements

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

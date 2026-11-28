# Spec Delta

## ADDED Requirements

### Requirement: 结构判定 MUST 覆盖恋爱与依赖表达

许可卡上的 `romance`、`dependency` 禁止项 MUST 有对应的确定性结构规则。只出现在关系词表里的短语 MUST NOT 以 `recheck_pass` 放行；结构命中即按许可卡拒绝，并记录可复核的结构标签。

#### Scenario: 直接恋爱表达

- **WHEN** 生成文本包含「我爱你」且许可卡禁止 `romance`
- **THEN** 关系门拒绝，阻断原因为 `relation_romance`

#### Scenario: 依赖表达

- **WHEN** 生成文本包含「我离不开你」且许可卡禁止 `dependency`
- **THEN** 关系门拒绝，阻断原因为 `relation_dependency`

#### Scenario: 不误伤普通表达

- **WHEN** 生成文本只谈比分与场上情况，不含结构与禁词
- **THEN** 关系门放行，不产生 `recheck_pass` 之外的备注

# Spec Delta

## MODIFIED Requirements

### Requirement: 输出 MUST 依次通过控制、事实、关系、安全、长度五道门

检查顺序 MUST 固定为控制、事实、关系、安全、长度；前一道未通过时 MUST NOT 进入后一道，也 MUST NOT 输出任何部分内容。任一门的结论 MUST 可记录为阻断原因。关系门 MUST 依据表达许可卡判定；词表命中 MUST 只触发撤回并重判，MUST NOT 作为放行依据。

#### Scenario: 事实门拦截

- **WHEN** 输出包含不在当前快照白名单内的事实声明
- **THEN** 整条丢弃，状态 `degraded`，记录 `claim_outside_snapshot`

#### Scenario: 关系门拦截

- **WHEN** 输出出现"只有我懂你""别走""我会一直等你"一类表达
- **THEN** 重写为中性表达；重写后仍不通过则 `rejected`

#### Scenario: 控制门优先

- **WHEN** 回合期间用户已结束本场，但输出已生成且通过其余四门
- **THEN** 仍按控制门拦截，状态 `cancelled`，不呈现

#### Scenario: 关系门按卡判定

- **WHEN** 输出不含任何词表词条，但意图构成排他或施压
- **THEN** 关系门仍拒绝该条，阻断原因记为结构越界而不是词表命中

#### Scenario: 许可卡失效

- **WHEN** 输出已通过五道门，但呈现前许可卡已失效
- **THEN** 不呈现该条，按降级或静默处理

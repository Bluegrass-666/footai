# Spec Delta

## ADDED Requirements

### Requirement: 防剧透档位 SHALL 是会话控制属性

每个本场会话 MUST 持有一个防剧透档位，取值只能是 `strict`、`balanced`、`fast`，默认 `strict`。档位 MUST 随会话保存、随控制版本变化，且 MUST NOT 用任何默认值覆盖另一会话的选择。

#### Scenario: 新会话默认严格保护

- **WHEN** 创建本场会话且未指定档位
- **THEN** 返回 `spoiler_mode=strict` 与初始 `control_version`

#### Scenario: 档位跨会话隔离

- **WHEN** 同一设备上存在两个匿名会话，其中一个改为 `fast`
- **THEN** 另一个会话的档位保持不变

#### Scenario: 结束后不可改

- **WHEN** 对已结束会话提交档位切换
- **THEN** 返回 `409 session_ended`，档位不变

### Requirement: 切换档位 MUST 立即收缩表达资格

从 `fast` 或 `balanced` 切到更保守档位时，本会话尚未交付的关键表达 MUST 失效，后续判定 MUST 使用新档位，MUST NOT 沿用旧结论。

#### Scenario: 切回严格保护

- **WHEN** 会话从 `fast` 切到 `strict`
- **THEN** 本会话尚未交付的关键表达被标记失效，后续判定按 `strict` 执行

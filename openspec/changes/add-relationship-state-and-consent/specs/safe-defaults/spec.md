# Spec Delta

## MODIFIED Requirements

### Requirement: 高风险开关 MUST 默认关闭并显式登记

所有 `FEATURE_*` 开关 MUST 在 `.env.example` 显式登记且默认值为 `false`；缺失登记或任一开关取 `true` MUST 使红线扫描失败。

#### Scenario: 八项齐全且关闭

- **WHEN** `.env.example` 登记八项 `FEATURE_*` 且全部为 `false`
- **THEN** 红线扫描通过

#### Scenario: 开关被开启

- **WHEN** 任一开关（如 `FEATURE_STABLE_IDENTITY`）被设为 `true`
- **THEN** 红线扫描输出 `FEATURE_DEFAULT` 阻断项并返回非零

#### Scenario: 开关未登记

- **WHEN** `.env.example` 缺少某一必需开关
- **THEN** 红线扫描输出 `FEATURE_MISSING` 阻断项并返回非零

#### Scenario: 九项齐全且关闭

- **WHEN** `.env.example` 登记九项 `FEATURE_*`（含新增的 `FEATURE_RELATIONSHIP_MEMORY`）且全部为 `false`
- **THEN** 红线扫描通过，报告列出九项

#### Scenario: 新增开关未登记

- **WHEN** 代码读取了 `FEATURE_RELATIONSHIP_MEMORY` 但 `.env.example` 未登记该项
- **THEN** 红线扫描输出 `FEATURE_MISSING` 阻断项并返回非零

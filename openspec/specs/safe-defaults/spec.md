# safe-defaults Specification

## Purpose

定义高风险能力开关的默认关闭与显式登记要求，以及红线扫描的阻断条件，使"默认安全"可以由脚本证明，而不是靠评审记忆。

## Requirements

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

### Requirement: 红线扫描 MUST 阻断敏感与外部配置

红线扫描 MUST 阻断真实密钥前缀、指向非本机且非保留域名的服务地址，以及被 git 跟踪的 `.env.local`；扫描 MUST NOT 打印密钥值。

#### Scenario: 出现真实密钥前缀

- **WHEN** 任一文本文件包含匹配的密钥前缀
- **THEN** 扫描阻断，只报告文件与行号，不打印值

#### Scenario: 外部服务地址进入配置

- **WHEN** 配置文件中出现非本机、非 `.invalid` / `example` 的服务地址
- **THEN** 扫描阻断并指出文件与主机名

#### Scenario: 本机变量文件入库

- **WHEN** `.env.local` 被 git 跟踪
- **THEN** 扫描阻断，并提示移除跟踪与轮换出现过的真实值

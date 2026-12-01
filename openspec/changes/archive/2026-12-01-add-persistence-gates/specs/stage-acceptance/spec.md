# Spec Delta

## ADDED Requirements

### Requirement: 持久化阶段 MUST 接入同一验收入口

`DB1`、`DB2`、`DB3` MUST 通过 `scripts/acceptance.ps1 -Stage <Stage>` 执行，与既有阶段同构；MUST NOT 以独立脚本作为唯一入口绕过该命令。

#### Scenario: 单独运行元数据门禁

- **WHEN** 执行 `acceptance.ps1 -Stage DB1`
- **THEN** 运行迁移元数据检查并生成 `docs/acceptance/DB1-<YYYYMMDD>.md`

#### Scenario: 绕过入口

- **WHEN** 某个变更只提供独立脚本、未接入 `acceptance.ps1`
- **THEN** 该阶段判定为未接入，门禁失败

### Requirement: 未验证 MUST 与通过分开计数

环境缺失（无 Docker、无 `POSTGRES_DSN`）时，依赖环境的检查 MUST 记为"未验证"，MUST 在报告与退出码中体现，MUST NOT 计入通过项；全部通过时退出码 MUST 为 0。

#### Scenario: 无数据库连接

- **WHEN** 未设置 `POSTGRES_DSN` 运行 `DB3`
- **THEN** 报告中该项为"未验证"，退出码非零，不得显示为通过

#### Scenario: 环境齐备

- **WHEN** Docker 与 `POSTGRES_DSN` 均可用且检查通过
- **THEN** 报告无"未验证"项，退出码为 0

### Requirement: DB 阶段报告 MUST 可追溯且不含连接串

每次执行 MUST 生成 `docs/acceptance/DB<n>-<YYYYMMDD>.md`，包含执行命令、原始输出摘要、逐项结果与未验证项；报告 MUST NOT 包含 DSN、口令、个人绝对路径或真实用户内容。

#### Scenario: 报告内容

- **WHEN** `DB2` 执行完成
- **THEN** 报告含命令、两遍结构导出的差异摘要与结论

#### Scenario: 报告泄露连接串

- **WHEN** 报告输出中出现 `POSTGRES_DSN` 的值
- **THEN** 视为门禁失败，需修正输出后重跑

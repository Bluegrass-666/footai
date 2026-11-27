# Spec Delta

## MODIFIED Requirements

### Requirement: 阶段门禁 SHALL 由单一入口执行

每个 D 阶段、VP 阶段与 CP 阶段 SHALL 可通过 `scripts/acceptance.ps1 -Stage <Stage>` 执行；该命令 MUST 依次运行该阶段适用的检查，并在任一检查失败、未实现或未配置时返回非零退出码。新增阶段 MUST NOT 以独立脚本绕过该入口。

#### Scenario: 全部检查通过

- **WHEN** 该阶段所有检查均通过
- **THEN** 命令返回 0，并生成结论为"通过"的报告

#### Scenario: 场景脚本缺失

- **WHEN** 阶段声明的场景脚本不存在
- **THEN** 该项标记为"未实现"，命令返回非零，报告列出该未验证项

#### Scenario: 产品文档根未配置

- **WHEN** 三处词汇检查需要附录A 但调用方未提供产品文档根
- **THEN** 该项标记为"未配置"，命令返回非零，不得跳过或视为通过

#### Scenario: 阶段脚本需要参数

- **WHEN** 阶段对应的场景脚本需要用参数限定范围（例如 `-Case vp1`）
- **THEN** 入口 MUST 传递该参数，且报告中的执行命令 MUST 显示完整参数，不得只显示脚本名

#### Scenario: 新增 CP 阶段

- **WHEN** 回合运行时进入 CP1 或 CP2 放行
- **THEN** `acceptance.ps1 -Stage CP1`（或 `CP2`）可执行，报告落 `docs/acceptance/CP1-<YYYYMMDD>.md`，格式与既有 D/VP 阶段一致

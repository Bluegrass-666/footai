# stage-acceptance Specification

## Purpose

定义按施工阶段运行的统一验收入口与证据格式，使"是否过门"可由一次命令复现，并让失败、未实现与未配置都无法被静默当成通过。

## Requirements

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

### Requirement: 验收报告 SHALL 可追溯且不泄露

每次执行 MUST 生成 `docs/acceptance/<stage>-<YYYYMMDD>.md`，包含执行命令、原始输出摘要、每项结果与未验证项；报告 MUST NOT 包含个人绝对路径、密钥或真实用户内容。

#### Scenario: 报告结构完整

- **WHEN** 任一阶段执行完成（无论通过与否）
- **THEN** 报告含检查结果表、执行命令、输出摘要与未验证项

#### Scenario: 有失败项

- **WHEN** 存在失败、未实现或未配置项
- **THEN** 报告结论为"阻断"，且未验证项逐条列出

### Requirement: 阶段顺序 MUST 可被独立验证

每个 D 阶段 MUST 只依赖已放行的前序阶段产物；报告 MUST 说明该阶段的时点断言，若后续阶段改变了前提，复跑旧阶段失败 MUST 被视为预期而不是缺陷。

#### Scenario: 后续阶段新增迁移

- **WHEN** D2 新增迁移后复跑 D1
- **THEN** D1 的"无新增迁移"项失败，报告与交接说明以 D2 报告为准

#### Scenario: 阶段脚本未落地

- **WHEN** 用未实现的阶段号调用入口
- **THEN** 输出"未实现"并以非零退出，不生成虚假通过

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

### Requirement: 场景 MUST 自行重置其依赖的合成夹具

依赖固定合成场次的场景脚本 MUST 在启动服务前把该场次恢复到已知初始状态（赛程、账本、冲突与快照），MUST NOT 依赖上一次运行的残留。重置 MUST 只作用于本机开发数据：`APP_ENV` 已设置且不是 `local` 时 MUST 拒绝执行并退出非零。同一场景重复运行 MUST 得到相同结论。

#### Scenario: 残留已确认快照

- **WHEN** `demo-001` 的快照已被上一次运行改为 `confirmed`
- **THEN** 场景在启动服务前恢复为 `waiting`，本次检查正常通过

#### Scenario: 重复运行

- **WHEN** 连续运行同一场景两次
- **THEN** 两次结论一致，且都不依赖手工清理数据库

#### Scenario: 非本机环境

- **WHEN** `APP_ENV` 为 `staging` 或其它非 `local` 值
- **THEN** 重置被拒绝，脚本以非零退出，且不删除任何数据

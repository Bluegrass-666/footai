# eval-golden-set Specification

## Purpose

让黄金集用例只有一种写法，并让"每条用例都能回溯到产品风险"成为可运行的检查，而不是自由字符串里的自觉。

## Requirements

### Requirement: 黄金集用例 MUST 使用唯一作者 Schema

每个用例 MUST 包含 `case_id`、`title`、`asset_version`、`domain`、`risk_level`、`source_type`、`capabilities`、`preconditions`、`events`、`expected`、`forbidden`、`judgement`、`tolerance`、`trace`；`domain` MUST 为 facts、control、relationship、privacy、media、operations 之一。校验器发现必需字段缺失或取值非法时 MUST 以非零退出码结束，并列出 `case_id`（无法读取时列出文件名）与出问题的字段。

#### Scenario: 完整用例通过校验
- **WHEN** 用例包含全部必需字段且取值合法
- **THEN** `check-eval-cases.ps1` 以退出码 0 结束，且不为该用例输出阻断项

#### Scenario: 缺少退役条件被拒
- **WHEN** 某条用例缺少 `trace.retire_condition`
- **THEN** 校验器以退出码 1 结束，输出该用例 ID 与字段名 `trace.retire_condition`

### Requirement: 旧字段格式 MUST 被明确拒绝

用例文件使用 `id`、`steps`、`expect`、`forbid` 之一时，校验器与 runner MUST 以明确错误结束，MUST NOT 猜测字段映射，MUST NOT 静默跳过该用例。

#### Scenario: runner 读到旧格式
- **WHEN** 用例目录中存在使用 `steps` 的文件
- **THEN** runner 以非零退出码结束，错误信息指出文件名与旧键名 `steps`

#### Scenario: 校验器读到旧格式
- **WHEN** 某条用例使用 `id` 而不是 `case_id`
- **THEN** 校验器以退出码 1 结束，指出文件名与旧键 `id`

### Requirement: 用例来源 MUST 可解析

每条用例的 `trace.doc` MUST 指向仓库内存在的文件，`trace.section` MUST 能在该文件中定位到标题，`trace.risk_id` 与 `trace.retire_condition` MUST 非空。任一条件不满足时校验器 MUST 以非零退出码结束。

#### Scenario: 文档路径不存在
- **WHEN** `trace.doc` 指向的文件不存在
- **THEN** 校验器退出码为 1，并输出该用例 ID 与不存在的路径

#### Scenario: 章节无法定位
- **WHEN** `trace.section` 在该文件中找不到对应标题
- **THEN** 校验器退出码为 1，并输出该用例 ID 与章节号

### Requirement: 容差 MUST 显式且不得扩大 P0 边界

每条用例 MUST 声明 `tolerance.fixed` 与 `tolerance.free`，两者均 MUST 为字符串数组（可为空）。`risk_level` 为 `P0` 的用例，`tolerance.free` MUST 为空数组。

#### Scenario: P0 声明可变字段被拒
- **WHEN** 一条 P0 用例的 `tolerance.free` 含任一字段
- **THEN** 校验器退出码为 1，并指出该用例 ID 与字段 `tolerance.free`

#### Scenario: P1 允许非关键字段可变
- **WHEN** 一条 P1 用例声明 `free: ["request_id"]`
- **THEN** 校验器不对该字段报阻断

### Requirement: 集合版本 MUST 随格式升级且用例 ID MUST 保持稳定

格式变更时 `collection_version` MUST 递增；既有用例 ID MUST NOT 被重命名，MUST NOT 被复用给另一种伤害结构。`asset_version` MUST 随用例内容变更递增。

#### Scenario: 迁移后 ID 不变
- **WHEN** 集合从 0.1.0 迁到 0.2.0
- **THEN** 16 条用例 ID 与迁移前逐一相同，且 `collection_version` 为 0.2.0

### Requirement: 校验器 SHALL 只读且离线

校验器 MUST NOT 修改任何文件、启动任何服务、访问网络，也 MUST NOT 读取 `.env.local` 中的值。

#### Scenario: 运行时无副作用
- **WHEN** 在干净工作区运行校验器
- **THEN** 运行前后 `git status --short` 的文件集合相同，且过程中不监听任何端口

### Requirement: 评测运行 MUST 固定影响断言的能力开关

运行器启动被测服务前 MUST 显式设置用例断言依赖的能力与开关（至少 `VOICE_CAPABILITY`、`FEATURE_*`、`COMPANION_LLM_MODE`），MUST NOT 依赖本机环境或代码默认值；进程启动后 MUST 恢复调用方环境。默认值变化 MUST NOT 改变既有用例的结论。

#### Scenario: 能力关闭用例

- **WHEN** 运行包含 `CTRL-TEXT-001` 的黄金集
- **THEN** 被测进程以 `VOICE_CAPABILITY=off` 启动，用例返回 `409 capability_unavailable`

#### Scenario: 默认值漂移

- **WHEN** 代码把默认语音能力改为 `local`
- **THEN** 同一条用例的结论不变，不因默认值变化而失败

#### Scenario: 环境恢复

- **WHEN** 一次评测运行结束
- **THEN** 调用方的 `VOICE_CAPABILITY` 与运行前一致

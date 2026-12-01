# schema-migration Specification

## Purpose
定义模式演进必须携带的可检查证据：每份迁移说明它改什么、为什么改、失败时停在哪、是否新增资料或删除边界；历史迁移被豁免但不被改写；任何一次全量重放都必须收敛到同一结构。

## Requirements

### Requirement: 新迁移 MUST 携带可检查的元数据块

`0025` 及以后的每个迁移文件 MUST 在 `BEGIN;` 之前包含 `@domain`、`@retention`、`@purpose`、`@data-impact`、`@compat`、`@rollback`、`@deletion`、`@verify` 八项注释键；缺任一项 MUST 判定该迁移不合格。

#### Scenario: 完整头块

- **WHEN** 一份新迁移八项齐全且值非空
- **THEN** 元数据检查通过，迁移可进入执行

#### Scenario: 缺少回退说明

- **WHEN** 新迁移未写 `@rollback`
- **THEN** 检查失败，报告指出文件名与缺失键名

### Requirement: 迁移标识 MUST 来自文件名且版本连续

迁移 MUST 命名为 `NNNN_短名.sql`；版本号 MUST 单调递增、MUST NOT 重复或复用。同一版本号出现两次 MUST 判定失败。

#### Scenario: 版本号重复

- **WHEN** 两个文件都以 `0025` 开头
- **THEN** 检查失败，列出冲突文件

#### Scenario: 版本号跳号

- **WHEN** 文件序列为 `0024`、`0026`
- **THEN** 检查失败，指出缺失的 `0025`

### Requirement: 基线内迁移 MUST 被豁免且 MUST NOT 被改写

`0001–0024` MUST 列入 `scripts/migration-baseline.txt`。对基线内文件，元数据检查 MUST 只报告缺口并保持通过；MUST NOT 要求补写、改写或重排这些文件。任何 `0025` 及以后的迁移 MUST NOT 被加入基线清单。

#### Scenario: 历史迁移缺元数据

- **WHEN** `0005` 未写 `@rollback`
- **THEN** 报告列出该缺口，检查仍通过

#### Scenario: 新迁移被加入基线

- **WHEN** 基线清单中出现 `0025` 之后的文件名
- **THEN** 检查失败，并提示该清单只用于历史豁免

### Requirement: 全量重放 MUST 收敛到同一结构

在同一数据库上连续执行两遍同一批迁移后，结构导出（`pg_dump --schema-only`）的差异 MUST 为空；任一差异 MUST 判定重放不幂等。

#### Scenario: 幂等迁移重复执行

- **WHEN** 24 个现有迁移连续执行两遍
- **THEN** 两次结构导出一致，检查通过

#### Scenario: 非幂等语句

- **WHEN** 某个迁移包含一次性的 `ALTER TABLE ... ADD COLUMN` 且未做存在性判断
- **THEN** 第二遍执行报错或结构出现差异，检查失败

### Requirement: 回填 MUST NOT 复活已撤回对象

迁移回填遇到已建立撤回屏障的对象、或历史记录缺少许可与删除状态时，MUST 跳过该对象并记录最小原因；MUST NOT 补一个默认允许值使其变为可用。

#### Scenario: 回填遇到墓碑

- **WHEN** 回填批次遇到已撤回的对象
- **THEN** 该对象被跳过，记录最小原因，不写入新值

### Requirement: 迁移 MUST 声明可停止的兼容阶段

每份迁移 MUST 在 `@compat` 与 `@rollback` 中写明：是否跳过双写或回填及其理由，以及失败时停在哪个兼容阶段、关闭什么能力。回退 MUST NOT 依赖删除已写入的数据。

#### Scenario: 跳过双写未说明理由

- **WHEN** 新迁移直接进入收紧阶段且 `@compat` 为空
- **THEN** 元数据检查失败

#### Scenario: 回退说明要求删除数据

- **WHEN** `@rollback` 写成"删除新表并回滚数据"
- **THEN** 审查判定不合格，要求改为停在兼容阶段的说明

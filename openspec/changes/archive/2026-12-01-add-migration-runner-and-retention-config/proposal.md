# Proposal

## Why

上一轮给迁移装上了"元数据"和"重放幂等"两道门禁，但真正执行迁移的仍是一段 `for f in *.sql; do psql -f; done`：它每次全量重放、从不读 `app.schema_migrations`，登记表因此既不能判断"哪些已应用"，也无法发现"已应用的迁移被改过"。与此同时，施工设计 §6 的保留期限仍只是文档里的一张表，代码没有任何可读来源——清理任务早晚会各自硬编码一个数字。

## What Changes

- **新增迁移 `0025`**：给 `app.schema_migrations` 增加 `checksum` 列；为 `0012`、`0023`、`0024` 补登记行（`ON CONFLICT DO NOTHING`）。历史文件不改写。
- **运行器改为版本门禁**：`migrate` 服务在执行每个文件前查询登记表，已应用则跳过；已应用的迁移文件校验和不符则拒绝执行并报错。
- **新增门禁 DB4**：临时库上用运行器连跑两遍——第二遍 MUST 执行 0 个文件；篡改已应用文件 MUST 被拒绝。
- **DB2 语义写明**：继续用"空库直接执行两遍"证明 SQL 幂等，与运行器的跳过行为分开证。
- **保留期限参数化**：`packages/gokit/config` 增加 R1 时长与 R4/R5 天数；R4/R5 未设置时是显式的"未定"状态，消费方 MUST 失败关闭，不得取默认数字。`.env.example` 同步。
- **不修改**任何服务的业务行为；不新增用户资料类别；不改变 `FEATURE_*` 默认值。

## Capabilities

### New Capabilities

- `retention-policy`: 保留等级参数的来源、缺省与"未定"语义；消费方在参数未定时 MUST 关闭对应能力而不是猜测期限。

### Modified Capabilities

（无。`schema-migration` 的既有要求不被改写，运行器门禁以新增要求加入。）

### Added Requirements to `schema-migration`

- 运行器 MUST 以 `app.schema_migrations` 判断已应用版本，MUST NOT 只依赖文件自身的幂等写法；
- 已应用的迁移文件与其校验和不一致时，运行器 MUST 拒绝执行并报告文件名；
- 历史登记缺口 MUST 由新的修复迁移补齐，MUST NOT 改写历史迁移文件。

## Impact

- `infrastructure/compose/compose.yaml`：`migrate` 服务的执行方式改变（所有成员的本地命令语义变化）。
- `infrastructure/database/migrations/0025_*.sql`：首个带八项头块的强制迁移。
- `scripts/`：新增 DB4 脚本；`acceptance.ps1` 增加 `DB4` 阶段。
- `packages/gokit/config`：新增保留参数解析与测试；`.env.example` 增加键名（值为空，标注待定）。
- 风险：运行器变化会让"改了历史迁移文件"从静默通过变成显式失败——这是预期行为，但需要一次全量重跑确认本地库不炸。

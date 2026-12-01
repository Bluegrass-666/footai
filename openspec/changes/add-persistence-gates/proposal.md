# Proposal

## Why

56 号把持久化写成一条"可解释的生命周期"，但仓库里这条承诺目前没有可执行证据：24 个迁移没有一份写明回退方式与验证项；`migrate` 每次全量重放、不读 `app.schema_migrations`；删除屏障只有场景脚本，没有数据库层的迟到写入断言。继续叠加新的数据工作之前，必须先让"迁移有元数据、删除有断言"从纸面变成门禁——否则每一次新表都只是在扩大一个无法自证的范围。

## What Changes

- 新增 `scripts/migration-baseline.txt`：把 `0001–0024` 列为基线。元数据检查只对 `0025` 及以后强制，历史迁移不追溯改写、不补编理由。
- 新增 `scripts/check-migrations.ps1`（门禁 **DB1**）：检查 `@domain / @retention / @purpose / @data-impact / @compat / @rollback / @deletion / @verify` 八项头块、版本号连续唯一、登记行与文件对应；基线内缺口只报告，不判失败。
- 新增 `scripts/check-migration-replay.ps1`（门禁 **DB2**）：空库连续执行两遍迁移，`pg_dump --schema-only` 两次结果 diff 必须为空。
- 新增 **DB3** 契约测试：撤回屏障建立后，迟到写入 MUST 被拒绝；测试落在 `services/privacy/internal/store/` 的新增测试文件里，不改任何实现。
- `scripts/acceptance.ps1` 增加 `DB1`、`DB2`、`DB3` 阶段，与既有阶段同构，报告写入 `docs/acceptance/DB<n>-<YYYYMMDD>.md`。
- 环境缺失（无 Docker、无 `POSTGRES_DSN`）时，DB2/DB3 MUST 记为"未验证"，MUST NOT 计入通过。
- **不修改** 迁移运行器本身、不新增业务表、不引入第三方迁移工具、不改变任何存储层语义或 `FEATURE_*` 默认值。

## Capabilities

### New Capabilities

- `schema-migration`: 迁移文件 MUST 携带可检查的元数据；迁移纪律遵循"扩展 → 双读写 → 回填核验 → 收紧"；基线内迁移豁免但不被改写；任何一次全量重放 MUST 收敛到同一结构。

### Modified Capabilities

- `stage-acceptance`: 在既有阶段门禁之外增加 DB 阶段族；"未验证" MUST 与"通过"区分，且 MUST 在报告中可见、MUST NOT 计入通过。

## Impact

- `scripts/`：新增 `check-migrations.ps1`、`check-migration-replay.ps1`、`migration-baseline.txt`；`acceptance.ps1` 增加三个阶段分支与报告段。
- `services/gateway/internal/store/`：新增测试文件一处（DB3 验证屏障后的控制写入被拒）；不改实现、不改 schema。
- `infrastructure/database/`：不新增迁移文件；README 的门禁与运行入口说明已按施工设计改写（本 change 不含新迁移）。
- 不新增用户资料类别，不扩大保留范围，不新增环境变量，不联网。
- 风险：DB2 依赖本机 Docker；在无 Docker 的机器上该门禁长期为"未验证"，须在报告中持续可见，而不是默认通过。

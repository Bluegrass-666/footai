# database — 迁移与数据生命周期

## 目的

承载结构演进：把"数据库不是尽可能多记住，而是能回答为什么存在、何时失效、谁能用、如何删除"落到表、约束与迁移步骤。

**不解决**：业务规则、角色语义、运营流程。

## 合同

原则与流程以 `product/docs/5.AI Coding工程实践/56-PostgreSQL持久化、迁移与数据生命周期-施工设计.md` 为唯一真源（六域归属、保留等级、P1–P8 流程、迁移元数据、门禁）。本文件只保留速查：

- **命名**：`NNNN_短名.sql`，版本号连续、不复用。
- **元数据**：`0025` 起文件头必须有 `@domain / @retention / @purpose / @data-impact / @compat / @rollback / @deletion / @verify` 键值块（施工设计 §5）；`0001–0024` 在 `scripts/migration-baseline.txt` 基线内，不追溯。
- **删除屏障**：`app.privacy_tombstones` 必须先于清理存在；写入、缓存、出站、迁移回填、备份恢复都要检查。
- **恢复**：从备份恢复后立即重放当前墓碑集合，再放行读取。
- **门禁**：`DB1` 元数据完整、`DB2` 全量重放幂等、`DB3` 防回写契约、`DB4` 运行器版本门禁；跳过记为"未验证"，不计通过。
- **保留参数**：R1/R4/R5 由 `packages/gokit/config` 读取（`RETENTION_*`，见 `.env.example`）；R4/R5 留空是"未定"，消费方 MUST 失败关闭，不得取默认天数。

**不做什么**：不在迁移中复活已删除资料；不用用户观察填补事实空缺；不为"未来分析"建长寿命组合索引。

## 场景验收

| 情境 | 期望 |
|---|---|
| 正常 | `migrate` 退出码 0；已登记迁移在 `schema_migrations` 有记录，登记缺口由 `DB1` 报告 |
| 删除屏障 | 建立墓碑后的迟到写入被拒绝（`DB3`） |
| 迁移回填 | 遇到已撤回对象跳过并记录最小原因，不补默认值 |
| 恢复演练 | 恢复到删除前备份后，被删资料仍不可见 |
| 降级 | 数据异常时服务收缩到最后确认快照 + 文字 + 退出 |

## 运行入口

```powershell
# DB1：迁移元数据（只读文件，不需要数据库）
pwsh scripts/check-migrations.ps1

# DB2：全量重放幂等（需要 Docker 与已启动的 postgres；临时库带随机后缀，结束即删）
pwsh scripts/check-migration-replay.ps1

docker compose --env-file .env.local -f infrastructure/compose/compose.yaml run --rm migrate
docker compose -f infrastructure/compose/compose.yaml exec postgres pg_isready -U app
docker compose -f infrastructure/compose/compose.yaml exec postgres psql -U app -d football_companion -c "select version, description from app.schema_migrations order by version;"
```

DB2 与 DB3 依赖本机环境（Docker / `POSTGRES_DSN`）。环境缺失时脚本返回退出码 3 并打印 `[UNVERIFIED]`——**那不是通过**，报告中记为"未验证"。

注意：当前 `migrate` 服务**每次全量重放全部 SQL**，不读 `app.schema_migrations`，也没有版本门禁与回滚脚本。登记表因此不能用来判断"哪些已应用"。修运行器是独立任务（施工设计 §8 T7），在此之前的正确性依赖每个迁移文件自身的幂等写法。

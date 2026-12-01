# Tasks

## 1. 修复迁移 0025

- [x] 1.1 新建 `infrastructure/database/migrations/0025_checksum_and_registry_repair.sql`：为 `app.schema_migrations` 加 `checksum text` 列；为 `0012`、`0023`、`0024` 补登记行；写自己的登记行；带八项 `@` 头块；验证：`pwsh scripts/check-migrations.ps1` 退出 0，且报告不再把 `0025` 计为基线缺口。
- [x] 1.2 在临时库上验证两条路径：旧库（先跑 `0001–0024` 再跑 `0025`）三个版本出现登记行且未重跑其 SQL；新库（全量按序）无重复行；验证：两次 `select version from app.schema_migrations` 结果分别含 24 与 25 行、无重复。

## 2. 运行器版本门禁

- [x] 2.1 改写 `infrastructure/compose/compose.yaml` 的 `migrate` 服务：执行前查询登记表，已登记则跳过；已登记且校验和不符则拒绝并指出文件；结束时输出 `applied=N skipped=M`；验证：对本地已迁移库连续运行两次，第二次输出 `applied=0` 且退出码 0。
- [x] 2.2 手工篡改验证：复制迁移目录到临时路径，改动一个已应用文件的一个字节后运行；验证：非零退出并指出该文件名，且不执行后续迁移。

## 3. DB4 门禁

- [x] 3.1 新建 `scripts/check-migration-runner.ps1`：创建临时库、用 `docker compose run --rm -e POSTGRES_DB=<tmp> migrate` 连跑两遍，断言第二遍 `applied=0`，结束删库；验证：有 Docker 时退出 0 并打印两遍统计。
- [x] 3.2 在同一脚本中增加篡改用例：第二遍前把已登记版本的校验和改成错误值（等价于文件被改，避免为临时挂载覆盖 volumes），断言运行器非零退出并给出 `checksum mismatch`；验证：退出码为 1 并指出文件。
- [x] 3.3 接入 `acceptance.ps1`：`ValidateSet` 加 `DB4`，分支调用上述脚本；无 Docker 时脚本返回 3，报告记"未验证"；验证：`-Stage DB4` 在有 Docker 时通过、无 Docker 时"未验证"且退出非零。

## 4. 保留参数

- [x] 4.1 在 `packages/gokit/config` 增加 `Retention`（R1 时长默认 15m；R4/R5 为指针，nil 表示未定）与三个键的解析；验证：`go test ./packages/gokit/config/` 通过。
- [x] 4.2 补用例：未设置 R4/R5 返回 nil；非法时长/整数拒绝启动；R1 未设置取默认；验证：三个用例分别断言。
- [x] 4.3 更新 `.env.example` 与 `infrastructure/database/README.md`：列出三个键、单位与"未定"含义；验证：`pwsh scripts/check-defaults.ps1` 通过。

## 5. 集成验证与文档收口

- [x] 5.1 依次运行 `-Stage DB1`、`-Stage DB2`、`-Stage DB4`，报告留在 `docs/acceptance/`；验证：三份报告存在，DB4 报告含两遍统计。
- [x] 5.2 更新 `56-…-施工设计.md` §8：把 T6、T7 标为已落地，写明 R1 默认值仍是待验证假设、R4/R5 未定；验证：文档状态表与仓库一致。

## Workflow follow-up

- 评审通过后归档本 change，并同步 `schema-migration` 与 `retention-policy` 主规格。
- 保留参数真实数值的确定属于后续产品决策，不在本 change 内。

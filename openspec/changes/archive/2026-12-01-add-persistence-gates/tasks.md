# Tasks

## 1. 基线清单与 DB1（元数据门禁）

- [x] 1.1 新建 `scripts/migration-baseline.txt`，逐行列出现有 24 个迁移文件名（`0001`–`0024`），`#` 开头为注释；验证：`Get-Content` 行数（去注释）为 24，且不含 `0025` 及之后的文件名。
- [x] 1.2 新建 `scripts/check-migrations.ps1`：解析 `-- @key: value` 八项头块、检查版本号连续唯一、检查文件内是否写登记行、对基线清单内文件只报告；验证：直接运行时 `0005` 等历史文件以"缺口"形式出现但退出码为 0。
- [x] 1.3 在临时目录造一份缺 `@rollback` 的 `0025_*.sql`；验证：`check-migrations.ps1` 退出码为 1 并打印文件名与缺失键；删除临时文件后恢复退出码 0。
- [x] 1.4 在 `infrastructure/database/README.md` 的"运行入口"补一条 `pwsh scripts/check-migrations.ps1`；验证：按 README 原样复制命令可执行并得到与 1.2 一致的结果。

## 2. DB2（全量重放幂等）

- [x] 2.1 新建 `scripts/check-migration-replay.ps1`：创建带随机后缀的临时库，对全部迁移连续执行两遍，分别 `pg_dump --schema-only` 并 diff，结束时删除临时库；验证：本机有 Docker 时运行一次，diff 为空且退出码为 0，临时库已删除。
- [x] 2.2 在临时目录造一份非幂等语句（无存在性判断的 `ADD COLUMN`）并指向该目录运行；验证：脚本退出码为 1 且输出差异摘要。
- [x] 2.3 在脚本注释与 `infrastructure/database/README.md` 写清无 Docker 时的判定（"未验证"，不打印通过）；验证：无 Docker 环境下运行输出"未验证"且退出码非 0。

## 3. DB3（防回写契约测试）

- [x] 3.1 在 `services/gateway/internal/store/` 新增测试文件（实施时由 privacy 调整到此：privacy 只有建屏障的写入，真正拒绝迟到写入的是 gateway 的会话控制路径）：建会话 → 建墓碑 → `UpdateControls` MUST 返回 `ErrSessionDeleted`；验证：设置 `POSTGRES_DSN` 后 `go test ./services/gateway/internal/store/ -run Tombstone` 通过。
- [x] 3.2 无 `POSTGRES_DSN` 时 `t.Skip` 并打印固定标记（如 `UNVERIFIED: POSTGRES_DSN`）；验证：不设 `POSTGRES_DSN` 运行同一命令输出该标记且测试被跳过。
- [x] 3.3 验证边界：`git diff --name-only` 在本组完成后只出现新增测试文件，没有任何 `internal/store/*.go` 实现文件被修改。

## 4. 接入 `acceptance.ps1`

- [x] 4.1 在 `scripts/acceptance.ps1` 的 `ValidateSet` 加入 `DB1`、`DB2`、`DB3`，并为三者各加一条分支调用对应脚本；验证：`pwsh scripts/acceptance.ps1 -Stage DB1` 能执行且生成 `docs/acceptance/DB1-<YYYYMMDD>.md`。
- [x] 4.2 报告中增加"未验证"一节（为空也写"无"），并把 DB2/DB3 的 skip 映射为未验证与退出码 1；验证：无 `POSTGRES_DSN` 运行 `-Stage DB3`，报告"未验证"节列出该项且退出码非 0。
- [x] 4.3 验证既有阶段未受影响：`pwsh scripts/acceptance.ps1 -Stage D1` 与改动前行为一致（同一份报告结构、相同退出码语义）。

## 5. 集成验证与文档收口

- [x] 5.1 连续运行 `-Stage DB1`、`-Stage DB2`、`-Stage DB3`，把三份报告留在 `docs/acceptance/`；验证：三份报告存在，且未验证项与当时环境一致。
- [x] 5.2 更新 `product/docs/5.AI Coding工程实践/56-…-施工设计.md` §8：把 T1–T4 标注为已落地，并记录与文档不一致之处（如 DB1 只读文件、不做数据库对账）。

## Workflow follow-up

- 评审通过后归档本 change，并同步 `schema-migration` 与 `stage-acceptance` 主规格。
- 归档后再单独立项"迁移运行器修复"。

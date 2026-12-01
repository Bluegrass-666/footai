# Design

## Context

变更动机见 `proposal.md`。这里只列影响做法的现状：

- 迁移是手写 SQL，`infrastructure/compose/compose.yaml` 的 `migrate` 服务用 `for f in *.sql; do psql -f; done` 全量重放，不读 `app.schema_migrations`，无版本门禁、无回滚脚本。
- 24 个迁移中 21 个写入登记行；`0012`、`0023`、`0024` 没有。
- 数据库相关 Go 测试以 `POSTGRES_DSN` 为开关，缺失时 `t.Skip`；仓库没有 Testcontainers。
- `scripts/acceptance.ps1` 已有 52 个 Stage 码，报告写入 `docs/acceptance/`，退出码约定为 0 = 全通过、1 = 失败/未实现/未配置。
- `services/privacy` 的 `go.mod` 未声明 pgx、无 `go.sum`，目前依赖 `go.work` 的并集才能构建。

## Goals / Non-Goals

**Goals:**

- 让"新迁移缺元数据"在合入前被指出，且不需要连数据库；
- 让"全量重放是否幂等"成为可重复的事实，而不是对 `IF NOT EXISTS` 的信任；
- 让"删除后迟到写入被拒"有一条带名字的断言；
- 三个门禁都接进 `acceptance.ps1`，跳过的检查在报告里是"未验证"而不是"通过"。

**Non-Goals:**

- 修迁移运行器、加版本门禁或校验和；
- 引入 goose / atlas / dbmate；
- 给 `0001–0024` 补写元数据；
- 新增任何业务表、字段或索引；
- 改变 `services/privacy` 的实现语义。

## Decisions

### D1 元数据放在迁移文件头，而不是侧车文件或登记表

文件头注释与迁移同生共死：删迁移文件时元数据一起消失，不会留下描述不存在对象的孤儿记录。侧车文件（`NNNN.json`）会与 SQL 分叉；登记表 `description` 只有一行短名，承载不了七项内容；集中登记表靠手工维护，必然腐坏。

代价是解析靠正则。缓解：格式固定为 `-- @key: value`，每键一行，`check-migrations.ps1` 对格式不符的文件报"无法解析"，而不是静默跳过。

### D2 历史迁移用基线清单豁免，而不是补写

`scripts/migration-baseline.txt` 一行一个文件名，`#` 开头为注释。DB1 对清单内文件只报缺口、不判失败；对清单外文件按硬门检查。

未选"给 24 个历史迁移补元数据"：历史迁移的真实意图已不可完整复原，补写等于编造（DEC-0008）。未选"只对新增严格但没有清单"：脚本无法区分"老文件"与"新文件漏写"，会把基线与新改动混为一谈。清单是显式的，且一旦出现 `0025` 之后的文件名即判失败，堵住绕过路径。

### D3 DB1 是纯静态脚本，不依赖数据库

元数据、版本连续性、登记行对应关系都能只读文件回答。放在最前面，意味着最常见的错误（漏写 `@rollback`）在毫秒级被指出，不需要 Docker。

登记行检查只能回答"文件里有没有写 `INSERT INTO app.schema_migrations`"，不能回答"数据库里是否真的存在"。这是有意接受的局限：真正的对账属于运行器修复（非目标）。

### D4 DB2 在临时库里连跑两遍，并比对结构导出

步骤：用 `docker compose exec postgres` 创建一个带随机后缀的临时库 → 对两份 `pg_dump --schema-only` 分别执行全部迁移 → 各自导出结构 → `diff`。临时库在结束时删除。

未选"在开发库上重跑"：会污染本地数据，且第二遍的输入不再是空库。未选"改 compose 的 `migrate` 服务"：那会同时改变所有成员的本地命令，属于运行器修复的范围。未选 Testcontainers：引入新依赖，且与既有"有 DSN 才跑"的风格冲突。

差异判定为**任何非空 diff**，包括注释与 owner 差异——先严格，若出现噪声再收敛为只比对表、列、索引与约束。

### D5 DB3 落在 gateway store 的新增测试文件，跳过即"未验证"

测试直接建会话与墓碑，再调用 `UpdateControls` 断言 `ErrSessionDeleted`。文件放在 `services/gateway/internal/store/`，不改任何实现文件。无 `POSTGRES_DSN` 时 `t.Skip` 并打印固定标记 `UNVERIFIED:`，供 `acceptance.ps1` 识别为"未验证"；`acceptance` 把 skip 映射为未验证并返回非零，与既有"未配置即非零"一致。

实施时由 proposal 的 `services/privacy` 调整到此：privacy 只有"建屏障"的写入，真正会拒绝迟到写入的是 gateway 的会话控制路径，把断言放在能证明拒绝的一侧才有证据价值。

未选"用 scenario 脚本承担"：`scenario-deletion.ps1` 验证的是 HTTP 语义，不覆盖"异步任务晚于删除"的写入路径。

### D6 三个阶段接进 `acceptance.ps1` 的 ValidateSet 与分支

与既有阶段同构：新增分支调用对应脚本，汇总结果，生成 `docs/acceptance/DB<n>-<YYYYMMDD>.md`。报告必须带"未验证"一节，即使为空也要写"无"。

### D7 运行器修复推迟到独立 change

修运行器要补 `0012/0023/0024` 登记、决定"重放幂等"是否保留，是新的合同。把 DB2 放在它之前，等于先有断言再改实现——顺序反了会失去唯一的保护。

## Risks / Trade-offs

- [DB2 依赖 Docker 与 psql，无环境的机器上永远"未验证"] → 报告显式列出；README 给出手工执行命令；不把未验证计入通过。
- [临时库与开发库共用同一 Postgres 实例，误删风险] → 库名带随机后缀，只删本次创建的库，删除前校验前缀。
- [正则解析对格式敏感，作者可能写成 `-- @purpose=...`] → 只接受 `-- @key: value`；格式错误单独报"无法解析"，不与"缺键"混为一谈。
- [基线清单被滥用] → DB1 发现 `0025+` 出现在清单中即失败；DEC-0008 把该情形列为需重新决策的信号。
- [`services/privacy` 模块缺 pgx 依赖声明，单独构建会失败] → DB3 通过 `go.work` 运行；若 CI 改为逐模块构建，需先补 `go.mod`/`go.sum`（不在本 change）。
- [DB2 的严格 diff 可能因 owner/comment 产生噪声] → 先按严格判定交付，出现噪声时收敛比对范围并在 design 中记录理由。

## Migration Plan

无 schema 变更，无需数据迁移。

- 上线：合入脚本、基线清单与 `acceptance.ps1` 分支；首次运行 DB1 会给出基线内的缺口报告（预期非空，但不失败）。
- 回退：删除三个阶段分支与新增脚本即可，不影响任何既有阶段与数据库结构。

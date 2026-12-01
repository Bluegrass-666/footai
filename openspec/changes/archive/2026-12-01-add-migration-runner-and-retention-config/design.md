# Design

## Context

动机见 `proposal.md`。影响做法的现状：

- `migrate` 服务：`postgres:16-alpine`，挂载 `../database/migrations:/migrations:ro`，命令是 `for f in /migrations/*.sql; do psql ... -f "$f"; done`，不读登记表。
- `app.schema_migrations` 只有 `version / description / applied_at`；`0012`、`0023`、`0024` 没有登记行。
- 仓库强制 LF（`.gitattributes`：`* text=auto eol=lf`），因此文件哈希跨平台一致。
- 门禁 DB1（元数据）、DB2（重放幂等）、DB3（防回写）已接入 `acceptance.ps1`；DB2 通过"空库直接执行两遍文件"证明 SQL 幂等，与运行器无关。
- `packages/gokit/config` 只读进程环境变量，缺失或非法即拒绝启动；`FEATURE_*` 未设置视为 false。

## Goals / Non-Goals

**Goals:**

- 运行器按登记表跳过已应用版本，并把"已应用文件被改过"变成显式失败；
- 补齐历史登记缺口，且不碰历史文件；
- 保留期限有唯一来源，未定时能失败关闭。

**Non-Goals:**

- 引入第三方迁移工具；
- 自动回滚（down 脚本）；
- 给 R4/R5 定出具体天数；
- 改造任何服务的业务行为。

## Decisions

### D1 运行器仍留在 compose 服务内，用 sh + psql 实现

不新增工具、不新增二进制。跳过逻辑是一个循环：取版本号 → 查询登记 → 已登记则跳过 → 未登记则执行并登记。

未选"改成独立 PowerShell 脚本"：那会把执行入口从容器移到宿主机，改变所有成员的调用方式，且与「compose 是唯一入口」的既有约定冲突。

### D2 校验和用 sha256sum，存 `checksum` 列，NULL 表示基线豁免

文件在容器内以只读挂载存在，`sha256sum` 即可；仓库强制 LF，跨平台哈希一致。`checksum` 列由 `0025` 添加，既有的 21 条登记行保持 NULL——代表"早于校验和时代"，运行器不比对。

未选"在 SQL 里算哈希"：需要扩展或编码技巧，且不如文件系统直算直观。

### D3 登记缺口用 `0025` 修复迁移补，不改历史文件

`0025` 做三件事：加 `checksum` 列、为 `0012/0023/0024` 补 `INSERT ... ON CONFLICT DO NOTHING`、写自己的登记行。它是第一份受八项头块强制的迁移，DB1 会真正开始咬人。

未选"直接改 `0012/0023/0024` 文件补 INSERT"：违反"基线内迁移不得改写"，且旧库不会重放这些文件，补了也无效。

### D4 DB2 与 DB4 分工，避免断言退化

- **DB2 保持原样**：空库直接执行两遍文件、比对结构——证明 SQL 自身幂等；
- **DB4 新增**：用运行器对临时库连跑两遍，第二遍 MUST 输出 `applied=0`；再把该版本的已登记校验和改成错误值，运行器 MUST 非零退出并指出文件。

  篡改走"改登记值"而非"改文件"：两者对运行器等价（比较的是文件哈希与登记值），但改文件需要为临时目录覆盖 compose 的 volumes，反而引入新的失败面。

若不拆开，运行器一旦支持跳过，DB2 的"第二遍"会变成空跑，diff 恒为空——门禁变成安慰剂。

### D5 保留参数：R1 有默认，R4/R5 是显式"未定"

```go
type Retention struct {
    R1RecoveryWindow       time.Duration        // 默认 15m（候选假设）
    R4ResponsibilityWindow *time.Duration       // nil = 未定
    R5BackupDays           *int                 // nil = 未定
}
```

- 键名：`RETENTION_R1_RECOVERY_WINDOW`、`RETENTION_R4_RESPONSIBILITY_WINDOW`、`RETENTION_R5_BACKUP_DAYS`；
- 非法格式（不是时长/整数）MUST 拒绝启动，与既有配置约定一致；
- 未设置 R4/R5 是合法的"未定"，不触发启动失败——因为没有消费者需要它，硬塞默认值等于编造；
- 消费方取到 nil 时必须失败关闭。

未选"全部默认成具体天数"：没有证据支撑，且会让"未定"从系统里消失，日后没人知道那个数字是拍的。

### D6 `.env.example` 只列键与空值

每个键附一行注释说明单位与"未定"含义；不写任何疑似真实的期限，避免被当成已确认值复制。

## Risks / Trade-offs

- [运行器改动让"改历史文件"从静默通过变为失败] → 这是目的；上线前对本地库跑一次确认无意外。
- [0025 之前的登记行 checksum 为 NULL，篡改仍不被发现] → 已在 spec 写明豁免；要追溯只能在后续单独决策。
- [compose 的 `$$` 转义与多行脚本易写错] → DB4 直接覆盖该路径；写错会立即被门禁抓到。
- [R1 默认 15 分钟仍是拍的值] → 配置注释与施工设计 §6 均标注"待验证假设"，改值需要决策记录。
- [没有消费者接入 R4/R5，测试只证明解析] → 接受；真正的证据在消费方接入时补齐。

## Migration Plan

1. 合入 `0025` 后，旧库执行一次运行器即可补齐登记行；新库按序执行，无重复。
2. 回退：`0025` 只加列与补行，保留即可；运行器若需回退，恢复 compose 的循环命令（不删除已加列）。
3. 上线顺序：先 `0025` 与运行器同时进，再跑 DB1/DB2/DB4 取证。

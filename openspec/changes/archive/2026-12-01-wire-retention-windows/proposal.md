# Proposal

## Why

`retention-policy` 的第一条要求是"保留期限只有一个配置来源、业务代码 MUST NOT 内联期限数值"，但 `scripts/operator-retention.ps1` 里直接写着 `interval '30 days'`、`'90 days'`、`'7 days'`——这是唯一一处仍在违反自己规格的清理入口。同时，R1/R2 的到期语义没有写明，容易被误读成"还缺一个后台清理作业"，从而引入没人需要的调度。

## What Changes

- `scripts/operator-retention.ps1` 的三个窗口改为从进程环境或 `.env.local` 读取，键名：
  - `OPERATOR_RETENTION_DRAFT_DAYS`（草稿，缺省 30）
  - `OPERATOR_RETENTION_AUDIT_DAYS`（审计，缺省 90）
  - `OPERATOR_RETENTION_IDEMPOTENCY_DAYS`（幂等记录，缺省 7）
- 三个缺省值**就是当前行为**，本轮不改数值；非法值（非正整数）MUST 使脚本非零退出，MUST NOT 回退默认。
- 脚本输出实际生效的三个窗口，dry-run 也能看出"用的是哪个值"。
- 文档写明：R1/R2 的"不可调用"由**读时过滤**实现（`authorization_grants.expires_at`、召回路径已在查询里判断），本轮**不新增**清理作业；物理清理不在本 change。
- `.env.example` 同步三个键与单位说明。
- **不做**：备份恢复演练（58 号）、R5 数值、R4 其他对象、定时调度。

## Capabilities

### New Capabilities

（无）

### Modified Capabilities

- `retention-policy`: 新增两条要求——运营清理窗口 MUST 来自配置而非内联；用户资料到期 MUST 以读时过滤实现，不得以"缺清理作业"为由扩大范围。

## Impact

- `scripts/operator-retention.ps1`：读配置、校验、输出窗口。
- `.env.example`：新增三个键（值等于现有行为）。
- 文档：`56-…-施工设计.md` §6 补一句 R2 读时过期的实现方式；`retention-policy` 主规格由归档同步。
- 不新增用户资料类别，不改任何服务代码，不引入新依赖。
- 风险：若 `.env.local` 中键值非法而脚本静默回退，会掩盖配置错误——因此明确要求非零退出。

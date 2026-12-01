# Design

## Context

动机见 `proposal.md`。影响做法的现状：

- `scripts/operator-retention.ps1` 用 `interval '30 days' / '90 days' / '7 days'` 直接写在 SQL 里，只清 `app.operator_drafts`、`app.operator_audit`、`app.operator_idempotency` 三张表。
- `retention-policy` 主规格要求保留期限只有一个来源、不得内联。
- 用户资料的到期过滤已经存在：`authorization_grants` 读取带 `expires_at is null or expires_at > now()`（`services/gateway/internal/store/consent.go`），召回路径同样过滤；不存在定时清理任务。
- `packages/gokit/config` 只服务 Go 进程；PowerShell 脚本不经过它。

## Goals / Non-Goals

**Goals:**

- 让运营清理窗口只有一个定义处，且改动不需要改 SQL 字符串。
- 把"R1/R2 靠读时过滤"写清楚，避免有人再补一个调度。

**Non-Goals:**

- 不改任何服务代码，不加定时任务，不动 R5。
- 不改 30 / 90 / 7 的数值。

## Decisions

### D1 配置由脚本直接读环境变量与 `.env.local`

脚本不是 Go 服务，不引入 gokit；读取方式与 `lib-schedule-scenario.ps1` 一致（先读 `.env.local`，再从进程环境覆盖）。

未选"给 gokit/config 加三个字段"：Go 服务不消费它们，加了就是死代码，反而让"唯一来源"变成两处定义。

### D2 键名用 `OPERATOR_RETENTION_*`

运营表的保留窗不是用户资料的 R4 受限责任窗，混用 `RETENTION_R4_*` 会让两类对象共用一个旋钮。

### D3 缺省值等于现有行为

30 / 90 / 7 是脚本当前的实际行为，写进缺省不构成新决策；输出中注明"缺省"而非"已确认"。

### D4 非法值非零退出

`abc`、`0`、负数都必须让脚本停下。静默回退缺省会让"以为改了、其实没改"成为常态。

### D5 R2 以读时过滤实现，不新增清理作业

到期即不可调用由查询条件保证，物理清理属于运行期治理（58 号及以后）。本 change 只把这条写进规格，不写调度器。

## Risks / Trade-offs

- [脚本与 CI 的环境变量优先级不同] → 明确"进程环境覆盖 `.env.local`"，并在输出里打印最终生效值。
- [有人把三个窗口当 R4 调] → 键名与文档都写明它们管的是运营表。
- [读时过滤分散在多个查询] → 本轮不重构；规格只要求"不可调用"，不给实现加耦合。

## Migration Plan

无数据迁移。合入后脚本行为与之前一致，只是数值来源变化；回退为恢复脚本内联常量。

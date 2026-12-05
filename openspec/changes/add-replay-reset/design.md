# Design

## Context

- `add-replay-admin` 已经把回放变成受控入口：facts 进程内运行器按场次单飞，账本写入沿用
  既有候选入口。回放操作幂等（来源 + 事件键），因此同一场重复播放不会产生新事件。
- 四场演示的真实数据已经在账本里（终场比分），房间进房按 0:0 显示，靠新快照版本推进；
  没有重置就不会有新的版本。
- 事实域的三张表在演示库里只承载这一场的公开事实，不承载用户资料、隐私或运营记录。

## Goals / Non-Goals

**Goals:**

- 点一次「点击回放」= 从 0:0 完整播一遍；同一场可以反复点。
- 重置失败时绝不启动回放，绝不留下半个账本。
- 行为完全由开关控制，默认关闭，回退只需改开关。

**Non-Goals:**

- 不做墓碑、归档或撤销窗口（产品选择 A：演示库直接删除）。
- 不提供通用的「删除任意场次」接口；重置只跟随一次启动请求，且只针对该场。
- 不改候选确认、冲突与撤回语义。

## Decisions

**1. 重置在「占住运行位之后、goroutine 启动之前」执行。**
运行器的 `Start` 增加 `beforeStart func(context.Context) error` 钩子：先查重与占位，
再执行钩子，最后才起 goroutine。这样并发请求会先拿到 `409 replay_in_progress`，
不会把正在播放的账本清空。替代方案是在 handler 里先重置再 Start——那样两个并发请求
都会先删一次，且可能删掉正在播放的数据，拒绝。

**2. 重置是单个事务，只删三张表的该场次行，再插入一条 waiting 快照。**
`store.ResetMatchFacts(ctx, matchID)`：`conflict_clusters`、`fact_ledger_entries`、
`match_snapshots` 按 `match_id` 删除，然后插入 `(match_id, version=1, state='waiting',
score_home=NULL, score_away=NULL)`。失败回滚并返回错误，handler 映射为 `503 reset_failed`。
替代方案是复用 SQL 脚本——脚本无法与启动请求原子绑定，也绕过了错误分类。

**3. 开关 `REPLAY_RESET_BEFORE_START` 默认 false，非布尔值拒绝启动。**
与既有开关规则一致。开关为真但 `REPLAY_ADMIN_ENABLED` 为假时端点根本不注册，重置也无从触发；
文档里写明两者的依赖关系。

**4. 契约升 2.17.0，只增加行为说明与 `reset_failed` 错误码。**
请求与响应字段不变，旧客户端不受影响。

**5. A 方案（直接删除）的边界写死在代码与文档里。**
表名是硬编码白名单，不接受参数；`match_id` 只来自白名单解析出的脚本，不来自自由输入。

## Risks / Trade-offs

- [删除不可恢复] → 只允许在演示库开启；开关默认关闭；运行手册写明「不要把该开关带到生产」。
- [重置与播放之间的空窗] → 事务提交后立刻启动，房间本来就按 0:0 显示，空窗不可见。
- [多实例部署时单飞失效] → 既有 `replay-control` 已声明单实例假设，这里沿用。
- [误删非本场数据] → 删除语句全部带 `match_id = $1`，且表名白名单固定；单测覆盖「其它场次不受影响」。

## Migration Plan

1. 部署 facts（含重置函数与开关读取），开关保持 `false`；行为与现在完全一致。
2. staging 设置 `REPLAY_RESET_BEFORE_START=true` 并重启 facts。
3. 验收：点播→0:0→推进→终场；再点播从头开始；并发 409 不重置。
4. 回退：开关置回 `false` 并重启，回到「只播放不重置」。

## Open Questions

（无）

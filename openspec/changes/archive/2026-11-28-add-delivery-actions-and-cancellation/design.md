# Design

## Context

动机见 `proposal.md`，行为契约见 `specs/`。影响实现的现状：

- `services/director` 已有纯函数 `eligibility.Evaluate(Input, Config) Result`，输出 6 种决策与原因码；判定记录写 `app.decision_record`。管理端点 `POST /v1/admin/eligibility/evaluate` 只在 local 注册，需 `LEDGER_ADMIN_TOKEN`。
- `services/gateway` 持有会话、控制版本、防剧透档位与观察；`GET /v1/watch-sessions/{id}` 已返回 `control_version`。
- `services/facts` 有公开快照 `GET /v1/matches/{id}/snapshot` 与会话范围快照 `companion-snapshot`。
- `services/realtime` 仍是空壳，没有长连接。
- 没有 `GET /v1/watch-sessions/{id}/snapshot`，也没有任何投递动作表。

## Goals / Non-Goals

**目标**

- 判定为 `deliver` 之后有可复核的动作记录，并且能回答"为什么没送达"。
- 四类失效（控制、事实、时效、运行）走同一个收敛入口。
- 客户端有一条最小读取路径能知道"现在能不能说"。

**非目标**

- 不做推送通道；不实现 WebSocket、信封、重连补播（55 号）。
- 不在本变更里生成角色文案（50 号已具备，投递只送"呈现意图"与类别）。
- 不做客户端界面。

## Decisions

### 1. 投递动作归 director，不新建服务

备选：放到 gateway（会话域）或新建 `services/delivery`。

判定与队列必须共用同一套输入（控制版本、事实版本、档位、时效），拆开就要复制判定输入或远程来回问。director 已经是判定所有者，把队列放在同一进程，入队与写判定记录能在一个事务里完成，避免"判了没入队"或"入了队没判定"。

路径仍挂在 `/v1/watch-sessions/{id}/deliveries`：前缀表达的是"这是本场会话的资源"，实际由 8085 提供，客户端按服务端口调用，不按路径前缀猜服务。

### 2. 取消靠比对 + 显式取消，不靠推送

备选：gateway 在控制变更时回调 director 取消。

没有可靠推送通道（55 号未做），回调会丢、会乱序。做法与 50 号一致：动作表里存建立时的控制版本与事实版本，送达前重新读一次，不一致就收敛；同时提供显式取消端点给"用户控制"这条路径做即时生效。两种入口写同一条终态，幂等。

### 3. 一判定一动作，替换产生新动作

`replace` 不修改旧动作的内容，而是把旧动作标 `replaced` 并为新版本另建一条。这样"旧内容有没有先于更正抵达"可以事后核对，也不会出现同一行被改写的审计黑洞。

### 4. 会话快照由 gateway 组合

备选：director 出快照。

快照的骨架是会话属性（状态、档位、控制），这些只有 gateway 有；事实部分调用 facts 的公开投影，与 50 号 `companion-snapshot` 同一手法。director 不持有会话生命周期，让它出快照会多一次跨服务读并引入新的状态副本。

### 5. 时效用四类保守默认

按 48 §8.3 的四个类别给默认值，全部集中在配置里，未经验证前不改：立即控制不排队（直接记录为 `delivered`）、低打扰状态 30 秒、关键事实 90 秒、氛围互动 15 秒。过期即 `expired`，不补发。

### 6. 门禁分三段

`DA1` 入队与列表、`DA2` 取消链与清扫、`DA3` 会话快照。理由与 CP1/CP2 相同：DA1 结束时用户看不到任何东西但链路可复核，DA2 才真正证明"能撤"，DA3 是读路径，出问题不会反向污染写路径。

## Risks / Trade-offs

- **跨服务读 gateway 控制版本失败** → 一律按"不可送达"处理并留原因码，不猜。
- **判定与入队不在同一事务** → 同一事务内写 `decision_record` 与 `delivery_actions`；单测覆盖事务回滚。
- **列表泄露候选或来源** → 字段白名单，SQL 只 select 允许列；脚本断言响应里不出现候选字段。
- **过期清扫与主动读取竞争** → 清扫用 `UPDATE ... WHERE state='queued' AND expires_at < now()`，行级幂等。
- **`decision_record` 无外键** → 动作表对记录只记标识不建外键，避免会话删除后记录连带消失。

## Migration Plan

1. 迁移 `0018` 只新增表与索引；回滚为 `DROP TABLE app.delivery_actions`。
2. 契约 1.7.0 只新增路径与枚举。
3. 新端点先在 local 注册；非 local 需要管理令牌，与 E1 一致。
4. 出问题可先停清扫循环（保留读取），不影响既有判定与问答链路。

## Open Questions

- 具体时效阈值需要产品或研究确认：实现按保守默认，数值集中在配置项，不改代码即可调整。
- 投递与客户端展示的耦合方式属 52/53 号，本变更只保证读取路径。

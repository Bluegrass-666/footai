# Design

## Context

- 现有回放是一个独立命令 `services/facts/cmd/replay-stream`：读脚本、按比赛分钟推进、
  通过 `store.ApplyCandidates` 逐批提交候选，确认与冲突沿用账本规则
  （见 `fact-stream-ingestion`）。`services/facts/internal/replay` 已经暴露
  `Parse`、`Batches` 两个纯函数，命令本身只是在外面套了节奏与数据库。
- facts 已有「管理端点 + `X-Admin-Token`」的先例（eligibility，仅 `APP_ENV=local`），
  常量时间比较与 `adminOnly` 包装可直接复用。
- gateway 已承担会话与权限边界，并有 `X-Watch-Session` 会话头校验。
- 客户端是公开可读的 Web 产物，任何写进 bundle 的令牌都等于公开令牌。
- 演示环境 `APP_ENV=staging`，公网入口在阿里云 VM 上有 basic auth。

## Goals / Non-Goals

**Goals:**

- 房间内一键启动本场回放，失败可解释、可回退。
- 脚本来源不可注入；管理令牌不出服务端。
- 重复点击不产生第二份账本操作。

**Non-Goals:**

- 停止/暂停回放、进度查询、回放状态持久化。
- 真实赛事源接入与多实例分布式单飞。
- 改动任何事实确认、冲突、更正与撤回语义。

## Decisions

**1. 回放在 facts 进程内以 goroutine 运行，复用 `internal/replay` + `store.ApplyCandidates`。**
替代方案是 `exec` 调用 `replay-stream` 二进制——这恰好是要避免的「按请求执行命令」，
且需要路径管理与进程回收，拒绝。进程内运行意味着回放生命周期与 facts 进程一致，
重启即结束，符合「只做启动」的首版范围。

**2. 脚本按 `match_id` 由服务端索引解析。**
启动时扫描 `<fixturesRoot>/*/events.json`，解析后建立 `match_external_id → 绝对路径`
索引，并校验路径仍在 fixtures 根内（拒绝符号链接逃逸）。请求只传 `match_id`；
解析不到返回 `404`，脚本校验失败返回 `422`。替代方案是请求里带脚本路径或命令——
直接排除。

**3. 单飞用进程内注册表（mutex），重复启动返回 `409 + 同一 replay_id`。**
注册表按 `match_id` 记录 `{replay_id, started_at, done}`；全局同时在跑上限默认 2。
选 `409` 而不是 `200 幂等` 的原因：前端需要区分「你刚点的这次是新的」还是「已经在跑」，
而服务端无法区分是谁点的；`409` 携带同一个 `replay_id`，前端统一按「进行中」处理，
同时保证不追加操作。

**4. 管理令牌留在服务端，由 gateway 转发。**
客户端只调用 `POST /v1/watch-sessions/{id}/replay`（校验 `X-Watch-Session` 与路径一致），
gateway 用自己环境里的 `REPLAY_ADMIN_TOKEN` 调 facts 的 `POST /v1/admin/replays`。
替代方案是客户端直连 facts 并在构建时注入令牌——Web 产物公开可读，等于公开令牌，排除。

**5. 开关与令牌走 gokit config，默认关闭。**
`REPLAY_ADMIN_ENABLED` 未设置视为 `false`，非布尔值拒绝启动（与 `FEATURE_*` 规则一致）；
`REPLAY_ADMIN_TOKEN` 只在开关为真时要求非空。未开启时 facts 与 gateway 都不注册路由，
一律 `404`，不暴露端点存在。

**6. 契约 2.15.0 → 2.16.0，纯新增。**
错误码固定为：`admin_token_required`(401)、`replay_not_found`(404)、
`replay_script_invalid`(422)、`replay_in_progress`(409)、`replay_limit_reached`(409)。

**7. 客户端状态机不变，只增加「调用」。**
`idle(黄) → playing(绿) → ended(红)`；启动成功或收到 `409 replay_in_progress` 都进入
`playing`；其它失败回到 `idle` 并给一条文字提示。`ended` 仍由「终场结语播完 10 秒」
触发，不依赖回放接口，避免把界面状态绑在运维接口上。

## Risks / Trade-offs

- [管理令牌泄露] → 只存在于服务端环境变量，运行手册要求 staging 使用独立随机值、
  泄露即轮换；客户端产物中不得出现该值（验收里用 grep 检查构建产物）。
- [回放 goroutine 阻塞或卡死] → 每批提交有 20 秒超时；失败即释放槽位并记日志；
  进程重启清空注册表。
- [注册表不持久，重启后「进行中」丢失] → 重启后再次启动会被当作新回放；
  演示可接受，运行手册写明。
- [扫描 fixtures 目录带入非预期脚本] → 只认 `events.json` 且必须 `Parse` 通过；
  非法脚本不进入索引。
- [gateway 新增路由扩大攻击面] → 开关默认关、要求会话头、不转发客户端请求体内容
  到 facts（只转发 `match_id` 与可选 `speed`）。

## Migration Plan

1. 先合入契约 2.16.0（合同先行）。
2. 部署 facts 与 gateway，开关保持 `false`；确认两个新路由均返回 `404`。
3. staging 设置 `REPLAY_ADMIN_ENABLED=true` 与随机 `REPLAY_ADMIN_TOKEN`，重启服务；
   验证 `401`（无令牌）与 `200`（正确令牌）。
4. 客户端发版，房间按钮接入。
5. 回退：把开关置回 `false` 并重启；客户端按钮回到「点击回放」并提示「演示未开启回放」。

## Open Questions

- 是否需要「停止回放」与进度查询？（首版不做，需要时另立变更。）
- 若将来多实例部署，全局单飞是否要改为分布式锁？（当前单实例假设。）

# Design

## Context

见 `proposal.md` 的 Why。设计受以下现状约束：

- CP5b 已交付 `director/internal/stage`：可见性、`DeriveState`、目录 `Catalog`/`Lookup`、内存 `Runtime`（去重与冷却）、`POST …/stage/actions` 一问一答。
- 客户端 `lib/stage`：`StageController`（本地先生效）与 `StageResult`（applied/ignored_stale/cancelled/degraded/failed）。
- 播放侧已有先例：`playback` 用前端拉取 + 版本比对收敛，无推送通道。
- 52 号施工设计已定：CP5c 不引入推送、不引入渲染 SDK。

## Goals / Non-Goals

**Goals:**

- 计划成为唯一可播放对象，带时效、可取消、可回执。
- 五类乱序都收敛到"少演一次"。
- 端侧八项核对可测、可复述。

**Non-Goals:**

- WebSocket 推送（55 号）。
- 真渲染与口型（CP5d 之后）。
- 把回执做成用户行为数据。

## Decisions

### D1 计划驻内存，按会话保存当前一份

`stage.Runtime` 扩展：每会话保存 `current plan` 与 `cancelled set`。签发新计划即作废旧计划（同一时刻只有一份有效）。

- 备选：落库。否——计划是秒级短时对象，落库只会多一张要清理的表，且重启后应重新签发而不是恢复。
- 代价：多实例需粘性会话，与 CP5b 的去重假设一致。

### D2 计划由 `POST …/stage/actions` 演化为签发，读取用 `GET …/stage/presentations`

保留 `POST …/stage/actions` 作为"请求一次动作"的入口（CP5b 已有），但它现在返回一份完整计划而不是裸 decision；新增 `GET` 用于重连后取当前计划（可能为空），`POST …/presentations/{pid}/cancel` 取消。

- 备选：直接改成 `POST …/presentations`。否——改路径会让 CP5b 的场景全部失效；保留入口、改变返回形状更平滑。
- 代价：动作请求的响应变大；旧客户端若只看 `decision` 仍兼容（保留该字段）。

### D3 八项核对是纯函数，客户端与服务端各跑一次

`stage.CheckEligibility(plan, now, ctx)` 为纯函数；服务端签发前跑一次，客户端播放前跑一次。客户端不信任服务端的时效，服务端不信任客户端的版本。

- 备选：只在服务端核对。否——网络延迟正是要防的；客户端必须在播放前复核。
- 备选：只在客户端核对。否——服务端要能拒绝明显过期的请求，避免把无效计划发出去。

### D4 回执走 `POST …/presentations/{pid}/receipt`，只记结果码

服务端只记录 `presentation_id`、结果码与相关版本到结构化日志；不落库、不聚合到用户画像。

- 备选：记到 `risk_events`。否——回执不是风险事件，混进去会污染隔离表。
- 代价：回执不可查询历史；排障靠日志。

### D5 事件登记但不推送

`presentation.plan` / `presentation.cancel` 记入 `events.md`，注明"本轮由拉取与本地状态落实，不引入推送"。

- 备选：不登记，等 55 号再说。否——事件名字与语义现在就要定，否则 55 号接进来时会重新命名。

## Risks / Trade-offs

- **计划与状态机漂移** → 计划签发只走 `stage` 包内的一条路径，`state` 与 `action` 同源（同一 `DeriveState` 结果）。
- **回执被当成使用数据** → 只记结果码与版本；评审检查日志字段。
- **客户端核对遗漏一项** → 八项写成一个纯函数并表驱动单测，缺一项即测试失败。
- **取消传播延迟** → 取消是本地先行（`cancelPresentation` 立刻停），服务端状态随后到达；与可见性同一手法。

## Migration Plan

1. 合同先行：两条路径 + 两个 schema + 两条事件，升次版本。
2. `Runtime` 扩展计划与取消集合；`CheckEligibility` 纯函数与单测。
3. 客户端 `submitPlan` / `cancelPresentation` / 回执。
4. `stage-scenario` 增 st11–st15；`acceptance -Stage CP5c`。
5. 回滚：客户端不请求计划即回到 CP5b 的一问一答；服务端保留路径不影响既有行为。

## Open Questions

- 计划时效的具体毫秒数按动作时长 + 网络余量定，实现时用常量表达，不影响合同形状。
- 是否需要把"当前计划"暴露给排障端点，属于运维便利，不影响合同。

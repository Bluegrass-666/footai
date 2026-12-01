# Proposal

## Why

CP5b 的动作请求是一问一答：拿到 `motion` 就演，没有时效、没有取消、没有版本。真实网络里会出现四种事故——旧计划晚到、取消先到计划后到、同一计划重复抵达、事实在播放中被更正。52 号 §5.3 要求这些都收敛到"更保守的那一个"，而不是"先演出来再补解释"。这一轮把动作请求升级成可带时效、可取消、可回执的**表演计划**，并让客户端在播放前逐条核对资格。

## What Changes

- 新增**表演计划**对象：`presentation_id`、`session_id`、`control_version`、`fact_snapshot_version`、`stage_state`、`action_id`、强度、`expires_at`、回退。计划 MUST 由服务端签发，客户端 MUST NOT 自行拼装。
- 新增**计划读取与取消**：`GET …/stage/presentations`（取当前有效计划）与 `POST …/stage/presentations/{pid}/cancel`；取消后同一计划 MUST 永久失效。
- 新增**端侧八项资格核对**：会话有效、控制版本一致、可见性非隐藏、低动态与强度允许、事实版本有效、用户未处于安静/结束/输入中、未超时效与冷却、资产已通过检查。任一不满足 MUST 回执 `ignored_stale` / `cancelled` / `degraded`，MUST NOT 先演。
- 新增**回执**：客户端上报 `applied / cancelled / degraded / failed / ignored_stale`，服务端只记录结果码与版本，不记用户内容。
- **乱序收敛**：旧计划按版本丢弃；取消优先于计划；重复抵达只执行一次；事实版本变化使旧计划失效；切低动态立即停掉超出新上限的计划。
- `events.md` 补 `presentation.plan` 与 `presentation.cancel` 两条登记（本轮由拉取与本地状态落实，不引入推送通道）。
- 不引入 WebSocket、渲染 SDK 与 L2/L3 动作。

## Capabilities

### New Capabilities

- `presentation-plan`: 定义表演计划的字段与签发方、时效与取消语义、端侧八项资格核对、五类乱序的收敛规则，以及回执的最小内容。

### Modified Capabilities

- `stage-state`: 「动作 MUST 只从目录取」补上"动作 MUST 以计划形式签发"，其余场景不变。

## Impact

- **契约**：`packages/contracts/openapi/openapi.yaml` 新增计划读取/取消两条路径与 `PresentationPlan` / `PresentationReceipt` schema，`info.version` 升次版本；`events.md` 增两条事件（登记数 29 → 31）。
- **服务**：`services/director/internal/stage`（计划签发、时效、取消、回执记录）；不新增表以外的持久化——计划驻内存即可（会话内短时对象）。
- **用户端**：`apps/companion_client/lib/stage/*`（`submitPlan` / `cancelPresentation` / 回执与八项核对），沿用已有 `StageResult` 枚举。
- **门禁**：`scripts/stage-scenario.ps1` 增 `st11..st15`；`acceptance.ps1 -Stage CP5c`；报告与交接卡。
- **不影响**：可见性三档、状态机与目录内容、资产台账、事实账本、语音与播放。

# Proposal

## Why

52 号的整条表演链还一行代码都没有，而它的每个动作都要建立在同一个前提上：**用户能决定角色在不在屏幕上**。现在客户端只有文字与语音面板，没有舞台概念；`stage.degraded` 事件登记了却没有发射方；共享显示只做到"不出声、不读私人资料"，没有任何地方规定"共享时角色也不能出现"。先立可见性，后面的状态机、动作目录与事件才有承载对象。

## What Changes

- 新增**舞台可见性**三档：`hidden` / `static` / `compact`。首次进入默认 `static`（最保守的可见形式），完整舞台不在本变更内。
- 新增舞台状态读写接口（gateway 侧统一入口）：读当前可见性与版本、用户切换可见性；切换 MUST 立即生效，客户端 MUST NOT 等网络往返才隐藏。
- 可见性随会话收敛：会话结束、删除、切共享显示时，舞台 MUST 自动进入更保守状态（`closed` / `hidden`），且不再接受新的表演计划。
- 客户端新增占位舞台组件 `apps/companion_client/lib/stage/*`：静态标识与紧凑占位两种呈现，暴露 `configureStage` / `hideStage` / `disposeSession` 三个入口，返回值限定为 `applied / ignored_stale / cancelled / degraded / failed`。
- 补 `stage.degraded` 的发射点（舞台因控制、共享显示或异常降级时写一条结构化日志）。
- 可见性 MUST NOT 写进表达许可卡、关系状态或任何用户资料；它只是本场的呈现条件。
- 不引入任何渲染 SDK、第三方素材或新 `FEATURE_*`；`FEATURE_LIVE2D_HIGH_INTENSITY` 保持 `false`。

## Capabilities

### New Capabilities

- `stage-visibility`: 定义舞台可见性的三档语义、默认值、切换的即时性、与会话/共享显示/结束的收敛关系，以及客户端占位组件的窄接口与返回值。

### Modified Capabilities

（无。共享显示交互在本能力内规定，不改 `shared-display` 的既有需求。）

## Impact

- **服务**：`services/director/internal/stage`（新建）、`services/director/internal/store`（舞台状态读写）、`services/director/cmd/director`（路由）；`infrastructure/database/migrations/0022_stage.sql`（每会话一行舞台状态）。
- **契约**：`packages/contracts/openapi/openapi.yaml` 新增舞台配置读写两条路径与 `StageConfig` schema，`info.version` 升次版本；`events.md` 的 `stage.degraded` 补发射方说明。
- **用户端**：`apps/companion_client/lib/stage/*`（新建占位组件与控制器）、`lib/main.dart` 房间页接入；设置区增加三档切换。
- **门禁与证据**：新增 `scripts/stage-scenario.ps1 -Case st1..st5`；`acceptance.ps1 -Stage CP5a`；报告与交接卡。
- **不影响**：事实账本、召回与许可、表达许可卡、语音与播放、风险动作；隐藏或静态时本场文字、提问、静音、结束与共享显示判定全部照旧。

# Design

## Context

见 `proposal.md` 的 Why。设计受以下现状约束：

- `services/director` 已有播放状态（`internal/playback`，`idle/armed/playing/stopped/ended/blocked`）与投递表；前端通过轮询 + 版本比对手法收敛。舞台沿用同一手法。
- 会话已有 `control_version`、`display_mode`（`personal` / `shared`）、`visibility_profile`；`shared_display` 白名单在服务端执行。
- 客户端只有 `main.dart` 的房间页与 `ask/`、`voice/` 两组面板，没有舞台组件；`packages/ui-tokens` 只有 README。
- `FEATURE_LIVE2D_HIGH_INTENSITY=false` 已登记；`stage.degraded` 事件已登记但无发射点。
- 52 号施工设计已定：首轮不做真渲染、可见性三档、事件走拉取。

## Goals / Non-Goals

**Goals:**

- 用户能选三档可见性，切换即时生效，且断网时也先停。
- 会话边界（结束、删除、共享显示）自动把舞台压到更保守状态。
- 客户端有一个可替换的占位组件，接口窄到后续接真渲染时不用改调用方。

**Non-Goals:**

- 动作目录、状态机、表演计划（CP5b/CP5c）。
- 真 Live2D 渲染、资产台账（CP5d 与授权门之后）。
- 推送通道（55 号）。

## Decisions

### D1 舞台状态在 director，按会话一行

新增 `app.stage_config`（`session_id` 主键、`visibility`、`version`、`degraded_reason`、`updated_at`）。读写都走 director。

- 备选：放在 gateway 的 `watch_sessions` 扩展列。否——舞台是"呈现条件"，与播放状态同属 director 的职责边界；放 gateway 会让呈现逻辑分散在两条路径上。
- 备选：只放内存。否——页面重开要能读到当前状态（规格要求"不恢复更早的选择"，但也不该每次重开都重置成默认）。

### D2 收敛用版本比对，不靠推送

客户端每次切换可见性本地先停，然后 `PATCH` 舞台配置并带上 `expected_version`；读到 `409 version_conflict` 即重读。会话结束/删除/共享显示由服务端在读取时**派生**为 `closed` / `hidden`，不额外写库。

- 备选：状态变化时服务端主动推。否——推送属 55 号。
- 备选：把派生结果落库。否——结束与共享显示是会话属性，落库会产生"库说 static、实际已结束"的分叉；读取时派生天然一致。

### D3 占位组件只有两个呈现

`StagePlaceholder` 渲染 `static` 与 `compact` 两种；本轮两者视觉相同（静态标识 + 文字状态），`compact` 的动作能力等 CP5b 的目录。组件对外只暴露 `configureStage` / `hideStage` / `disposeSession`。

- 备选：本轮就做完整舞台占位。否——没有动作目录时，完整舞台只是一个更大的空框。
- 代价：用户在 `compact` 与 `static` 之间切换时会发现没区别；界面文案要说明"更丰富的表现会在后续版本出现"。

### D4 可见性不进用户资料

`stage_config` 只挂在会话上，随会话结束失效；不写 `preferences`，不进 `authorization_grants`，不进关系状态。

- 备选：允许用户把"默认可见性"存成偏好。否——那是跨场偏好，需要许可卡与到期，不在本轮；且 52 §3.2 明确"下次默认值"是独立控制。

### D5 共享显示在服务端拒绝

共享显示时读取舞台返回 `403 unauthorized_scope`，写入同样拒绝；客户端按 `hidden` 渲染。

- 备选：返回 `200` + `hidden`。否——返回成功会让客户端误以为可以展示静态状态；拒绝更明确。

## Risks / Trade-offs

- **结束/删除后仍能读到旧舞台** → 读取时按会话状态派生 `closed`，st5 断言。
- **切共享显示后角色残留** → 服务端拒绝 + 客户端本地先隐藏；st4 断言 200ms 内消失。
- **断网时切换丢失** → 本地先生效，重连时以本地更保守状态覆盖并上报；st2 断言。
- **组件异常把文字拖下水** → 组件失败一律按 `hidden` 处理，文字面板独立挂载；返回 `degraded`。
- **compact 与 static 无差别被误认为缺陷** → 界面文案写清"更丰富表现后续版本出现"。

## Migration Plan

1. 合同先行：新增两条舞台路径与 `StageConfig`，升次版本；`events.md` 补 `stage.degraded` 发射方。
2. `0022_stage.sql` 建表（只加表，不改既有表）。
3. director 读写 + 派生收敛上线。
4. 客户端占位组件与设置项。
5. 回滚：客户端去掉组件即回到纯文字；服务端表可保留（无读取路径依赖）。不涉及数据迁移。

## Open Questions

- 三档档位名在界面上怎么措辞（"不显示 / 静态 / 紧凑"还是别的），属于文案，实现时定，不影响合同。
- 是否允许把当前档位保存在本机（`localStorage`），属于客户端便利，不影响服务端语义。

# Proposal

## Why

CP5a 给了用户"角色在不在屏幕上"的选择，但角色在里面什么也不做——没有状态，也没有动作目录。52 号最关键的一条承诺（**表演不泄露事实**）落在这里：待确认的进球候选不能被演成庆祝，已确认的短反应只能出现一次，用户打断之后同类动作在本场收缩。没有状态机与目录，CP5c 的事件也没有承载对象。

## What Changes

- 新增**表演状态机**：`baseline`、`awaiting`、`user_turn`、`quiet`、`closing`、`degraded` 六态可达；`reaction` 保留定义但合法输入要等动作门（L2）之后，本变更下任何输入都不会进入它。
- 新增**动作目录** `packages/contracts/stage/actions.md`：只收录 L0 与 L1 动作，每个动作带触发条件、最大时长、禁止情境与回退。目录之外的 `action_id` 一律 `no_motion`。
- 新增**去重与冷却**：同一 `fact_snapshot_version + action_id` 只执行一次；关键反应后必须回基线；用户打断后本场收缩同类动作。
- 新增**资产台账** `packages/assets/ledger.json`（占位资产首版）与校验脚本 `scripts/check-assets.ps1`：目录里每个动作引用的资产都必须存在、有回退、未过期。
- `compact` 从"与 static 相同"变为"static 加允许目录内的 L1 动作"；`static` 与 `hidden` 语义不变。
- 不引入渲染 SDK、第三方素材与 L2/L3 动作；不新增 `FEATURE_*`。

## Capabilities

### New Capabilities

- `stage-state`: 定义表演状态集合与合法迁移、由事实状态与会话控制推导状态的规则、动作目录的字段与准入、去重与冷却、以及用户打断后的收缩。

### Modified Capabilities

- `stage-visibility`: 「可见性 MUST 只有三档且默认最保守」里关于 `compact` 的描述从"本轮与 static 呈现相同"改为"static 加允许目录内的 L1 动作"，其余场景不变。

## Impact

- **契约**：`packages/contracts/stage/actions.md`（新建，动作目录）；`packages/contracts/openapi/openapi.yaml` 的 `StageConfig` 增加 `state` 字段与 `last_action`，`info.version` 升次版本。
- **服务**：`services/director/internal/stage`（状态机、目录装载、去重与冷却）；不新增服务与表。
- **资产**：`packages/assets/ledger.json`（占位资产）、`scripts/check-assets.ps1`。
- **用户端**：`apps/companion_client/lib/stage/*` 按状态渲染静态标识的细微差异（不引入动画库）。
- **门禁**：`scripts/stage-scenario.ps1` 增 `st6..st10`；`acceptance.ps1 -Stage CP5b`；`docs/acceptance/CP5b-<日期>.md`、`docs/handover/CP5b.md`。
- **不影响**：事实账本、召回与许可、表达许可卡、语音与播放、可见性三档的切换语义。

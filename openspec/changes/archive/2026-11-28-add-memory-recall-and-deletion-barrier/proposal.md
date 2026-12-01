# Proposal

## Why

CP4a 已经把"用户可以允许什么"立起来了，但**允许了也还没有任何地方去用**：`app.preferences` 与 `app.shared_records` 存得进、删得掉，却没有一条读取路径进入生成上下文，`memory.paused` 事件登记了却没有发射点，删除只覆盖写入端。方案 `51-关系状态、记忆与人格护栏.md` §4 的核心承诺是"召回必须有资格、事后必须查删除"，而这条只有在召回路径真实存在时才可能被证明或违反。本篇把这条路径接上，并让删除在召回上真正生效。

## What Changes

- 新增只读召回入口 `GET /v1/recall-context`（gateway，要求 `X-Watch-Session`）：按**当前会话 + 本人主体**返回最小结构化召回项（`kind`、`value`、`purpose`、`recalled_because`、`expires_at`、`recall_version`）。无资格时返回空列表，**不返回"没有记忆"之外的任何提示**。
- 召回资格固定为四项，每次召回重新判定：对象仍有效（未暂停、未删除、未到期、无撤回屏障）；与当前任务有直接关系；用户本场未选择安静或缩小范围；表达不会制造压力、剧透、尴尬、依赖或第三人泄露。保存不等于可用。
- 删除与暂停贯通召回：对象被暂停或删除、或存在撤回屏障时，**同一时刻起**不再出现在任何召回结果里；`DELETE_IN_PROGRESS` 期间召回整体关闭并返回 `memory_paused` 语义，不返回其余项。
- 在途生成复核：召回结果携带 `recall_version`；companion 在生成前与发送前各复核一次，版本不一致即丢弃召回内容、按无记忆作答。
- 补上 `memory.paused` 的发射点（用户暂停/恢复一项对象时发一次），以及 `MEMORY_PAUSED` / `MEMORY_SCOPE_DENIED` / `DELETE_IN_PROGRESS` 三个错误码。
- 关系状态派生补齐**对象存在性**：观赛许可生效但对应对象已被删除或过期时，该能力不再计入（修正 CP4a 遗留的"有卡无对象也叫可用"）。
- 客户端在角色引用保存过的内容时显示"为什么提起"与一键关闭入口；关闭后同场不再出现。
- 不新增资料类别、不新增表；不改任何 `FEATURE_*` 默认值。召回仍由 `FEATURE_RELATIONSHIP_MEMORY` 单一开关控制。

## Capabilities

### New Capabilities

- `memory-recall`: 规定"保存过的内容什么时候可以被提起"：四项召回资格、召回结果的最小形状与可解释来源、暂停与删除对召回的即时生效、在途生成的版本复核，以及用户可见的关闭入口。

### Modified Capabilities

- `relationship-state`: 「关系状态 MUST 由生效许可派生且不落库」补上对象存在性——许可生效但对象已删除/暂停/到期时不计入能力集，避免状态宣称一件服务实际用不了的能力。

## Impact

- **契约**：`packages/contracts/openapi/openapi.yaml` 新增 `GET /v1/recall-context` 与 `RecallContext` schema，`info.version` 升次版本；`packages/contracts/events/events.md` 的 `memory.paused` 从"已登记无发射点"变为有发射点（不新增事件名）。
- **服务**：`services/gateway`（`internal/store` 召回资格查询、`internal/recall` 资格判定、`cmd/gateway` 路由）；`services/companion`（`internal/gatewayclient` 召回调用、`internal/plan` 决策输入裁剪、`internal/turn` 生成前/发送前复核）。
- **数据库**：不新增表；如需要，仅加只服务该查询路径的索引（`0020_memory_recall.sql`）。
- **用户端**：`apps/companion_client/lib/ask/*` 显示"为什么提起"与关闭入口；`lib/profile_page.dart` 的对象行补暂停/恢复。
- **门禁与证据**：新增 `scripts/memory-lifecycle-scenario.ps1 -Case ml1..ml10`；`acceptance.ps1 -Stage CP4b`；`packages/evaluation/cases/relationship.json` 首版（R5/R6/R7 确定性用例）；报告 `docs/acceptance/CP4b-<YYYYMMDD>.md`、交接 `docs/handover/CP4b.md`。
- **不影响**：许可卡本身的分项与撤回语义、事实账本、语音链路、播放资格；未召回时 companion 的行为与 CP2 一致。

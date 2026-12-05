# Proposal

## Why

四场演示需要能被反复点播：进入任意一场点「点击回放」，从 0:0 开始、按 10 分钟脚本推进
到终场。但回放按「来源 + 事件键」幂等，账本已经有数据时第二次点击不会产生任何新事件，
房间会停在 0:0。要支持反复播放，必须在启动前把本场恢复到开赛前状态。

## What Changes

- `POST /v1/admin/replays` 增加**受开关控制的前置重置**：`REPLAY_RESET_BEFORE_START`
  为真时，先在本场范围内重置，再启动回放。
- 重置范围**只有三张表**：`app.conflict_clusters`、`app.fact_ledger_entries`、
  `app.match_snapshots`；随后插入一条 `waiting` 快照（version 1、比分为空）。
  不触达用户资料域、隐私域、审计与运营记录。
- 重置 MUST 在**单个事务**内完成，且 MUST 只作用于请求里的 `match_id`；
  失败返回 `503 reset_failed` 并 MUST NOT 启动回放，账本保持原样。
- 并发保护：同一场已有回放在跑时，请求 MUST 先得到 `409 replay_in_progress`，
  MUST NOT 触发第二次重置。
- 契约 `2.16.0` → `2.17.0`（行为说明与错误码，无破坏性变更）。
- 产品选择 A 方案：**直接删除，不留墓碑**。这是演示专用行为，默认关闭。

## Capabilities

### New Capabilities

（无新增能力）

### Modified Capabilities

- `replay-control`: 增加「回放前重置本场」的行为要求：受开关控制、事务内、
  只作用于本场、失败不启动、并发不重置第二遍。

## Impact

- `services/facts/internal/store`：新增 `ResetMatchFacts(ctx, matchID)`，单事务删除三张表
  并写入 `waiting` 快照。
- `services/facts/internal/replay`：运行器增加「占位后再重置」钩子，重置失败释放槽位。
- `services/facts/cmd/facts`：管理端点在开关开启时传入重置钩子。
- `packages/gokit/config`：新增 `REPLAY_RESET_BEFORE_START`（默认 false，非布尔拒绝启动）。
- `packages/contracts/openapi/openapi.yaml`：版本与 `reset_failed` 说明。
- `operations/runbooks`、`docs/handover`：配置、验收与回退。

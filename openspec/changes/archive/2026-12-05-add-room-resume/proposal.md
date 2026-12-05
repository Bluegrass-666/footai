# Proposal

## Why

没点「结束本场」就离开或刷新时，服务端的回放仍在跑；再进房间却按「新场次」展示成 0:0，
再点回放又接上了之前的进度——比分与时钟自相矛盾，演示时看着像坏了。

## What Changes

- 房间进场时先问一次本场回放状态（只读）：**是否有回放在跑**。
- 有回放在跑：左侧红色栏与上方比分显示**当前已确认比分**，按钮为黄色「**继续回看**」；
  点击走现有 409 续接路径，不重置，时钟按 `elapsed_minutes` 接上。
- 没有回放在跑：保持现状——0:0 + 「点击回放」，点击触发重置与从头播放。
- 用户点了「结束本场」后，回放不再属于任何本场：再进即「没有回放在跑」→ 0:0。
- 新增只读接口：gateway `GET /v1/watch-sessions/{id}/replay`（facts 侧仍走管理令牌，
  状态由 facts 给出）。契约 `2.18.0` → `2.19.0`。

## Capabilities

### New Capabilities

- `room-resume`: 回到房间时的续接展示：何时显示当前比分、「继续回看」文案、
  点击继续而不重置、结束本场后回到全新状态。

### Modified Capabilities

- `replay-control`: 增加「回放状态只读查询」要求（running、elapsed_minutes、speed、duration_minutes）。

## Impact

- `packages/contracts/openapi/openapi.yaml`：新增两个只读路径与版本。
- `services/facts`：回放注册表暴露只读状态；新增管理侧查询端点。
- `services/gateway`：会话级查询入口（带管理令牌转发）。
- `apps/companion_client`：进场查询、比分与按钮文案、续接点击路径。
- `docs/handover`：验收记录与回退。

# Proposal

## Why

左上角只有比分与状态，观众不知道回放播到第几分钟。需要一块按真实倍速走的比赛时钟，
让「现在第几分钟」一眼可见。

## What Changes

- 回放启动的成功响应增加 **`speed`（比赛分钟/真实秒）** 与 **`duration_minutes`（本场总分钟）**；
  客户端据此走时钟，不再猜倍速。
- 客户端在舞台**右上角**新增黑框时钟：点「点击回放」后从 00:00 起走，
  90 分钟场次每 1 秒走 9 秒比赛时间，120 分钟场次每 1 秒走 12 秒；终场停住，
  结束/删除本场立即停止；未点回放不显示。
- 时钟只是展示：不写入任何状态，不参与事实、提醒与播报时序。
- 契约 `2.17.0` → `2.18.0`（响应新增可选字段，向后兼容）。

## Capabilities

### New Capabilities

- `replay-clock`: 舞台右上角的比赛时钟：倍速来源、起点、停止条件、无法取倍速时隐藏。

### Modified Capabilities

- `replay-control`: 启动回放的 200 响应 MUST 带出本场倍速与总分钟数。

## Impact

- `packages/contracts/openapi/openapi.yaml`：两个回放入口的响应 schema 与版本。
- `services/facts`：启动响应填充 `speed`、`duration_minutes`。
- `services/gateway`：透传响应体（目前已原样透传，只需确认字段不被裁掉）。
- `apps/companion_client`：右上角时钟组件与启停。
- `docs/handover`：验收记录。

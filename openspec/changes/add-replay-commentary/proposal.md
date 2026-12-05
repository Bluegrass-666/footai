# Proposal

## Why

四场 10 分钟回放已经能播，点「点击回放」后比分随进球变化；但画面是静止的——没有任何事件被
说出来。演示需要角色跟着比赛说话：进球时一起开心，丢球时安慰「别灰心，还能追」。

## What Changes

- 新增专用开关 `REPLAY_COMMENTARY`（默认 `false`），**不改变任何 `FEATURE_*` 默认值**。
  开启后，回放期间每出现一个新事件就产出一条解说。
- **自动开始**：用户点「点击回放」后不再需要任何操作，事件到达即解说。
- **解说内容**：
  - 主队进球：分享喜悦，有球员就提球员；
  - 客队进球：安慰「别灰心 / 还能追」，不虚构后续；
  - 其它事件（黄牌、换人、阶段、终场）：一句话按事件类型播报；
  - 同一事件两次生成 MUST 不同（模型温度 + 句式轮换，不复用开场句式）。
- **展示与发声**：黑框显示「分钟 + 解说」，角色把同一句话念出来；仅文字模式下只显示不发声。
- **降级**：模型不可用或超时 MUST 使用确定性文案继续播报（仍区分主队/客队与事件类型），
  不阻塞事件流。
- **边界**：不得前瞻或剧透尚未发生的事件；待确认事件只能说「还在核对」；不使用用户内容。
- **停止**：回放结束（终场事件后 10 秒）、结束本场、安静或删除时立即停止。

## Capabilities

### New Capabilities

- `replay-commentary`: 回放期间的事件解说：自动开始、按事件类型与支持侧措辞、两次不同、
  降级、停止条件、仅文字模式。

### Modified Capabilities

- `proactive-alert`: 明确「回放解说」是与主动提醒并列的另一条投递路径——它由
  `REPLAY_COMMENTARY` 控制、以用户点击回放为授权来源，不要求 `FEATURE_PROACTIVE_COMPANION`
  与会话 `allow_proactive`；其余主动提醒规则不变。

## Impact

- `services/director`：按新事件产出解说投递（复用既有 delivery 通道与 `copy` 字段）。
- `services/companion`：解说文案生成（模型 + 确定性降级），复用现有 LLM 客户端。
- `packages/prompts`：新增解说提示词与版本说明。
- `apps/companion_client`：黑框显示解说、点击回放后自动接收、仅文字模式只显示。
- `packages/gokit/config`：新增 `REPLAY_COMMENTARY`。
- `operations/runbooks`、`docs/handover`：开关、验收与回退。

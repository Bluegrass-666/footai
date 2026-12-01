# Proposal

## Why

负责人 2026-11-30 决定把声音默认开给用户。此前 `VOICE_CAPABILITY` 未设置时按 `off` 处理，只有演示实例显式设 `local` 才出声，等于默认体验里没有声音。

规格里写死的是「默认关闭」，所以改默认不能只改代码：必须同时改规格并留下决定记录，否则下次没人说得清这是谁的决定、凭什么改的。

## What Changes

- gateway 未设置 `VOICE_CAPABILITY` 时按 `local` 处理（原为 `off`）。
- `voice-capability` 规格从「默认关闭」改为「默认 `local`，可显式 `off` 回退」。
- 决定记录写进 `operations/content-governance/voice-default-on-20261130.md`：含决定人、已知风险与豁免范围。
- **不改**：任何 `FEATURE_*` 默认值、合成链路实现、删除与撤回路径。

## Capabilities

### New Capabilities

（无）

### Modified Capabilities

- `voice-capability`：默认值语义从关闭翻转为开启，回退方式不变（显式 `off`）。

## Impact

- 代码：`services/gateway/cmd/gateway/main.go`（一处默认值）。
- 规格：`openspec/specs/voice-capability/spec.md`（归档时同步）。
- 文档：`docs/acceptance/CP3-*` 里「默认仍为 off」的表述过时，需在下次验收更新。
- 风险：参考音没有书面授权（内部演示边界仍然有效）；TTS 服务不可用时播放失败走既有降级。

## 失败与回退

- 回退：显式 `VOICE_CAPABILITY=off`，立即恢复仅文字；既有会话在下一次读取时按关闭语义呈现，不需要回滚数据库。
- 若默认开启导致用户投诉或出现未授权使用风险，按上面这条回退，不需要再改代码。

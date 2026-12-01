# Proposal

## Why

语音能力本身已实现并归档（`enable-voice-opt-in`），但真正向用户开声还缺两件非代码事项：参考音的书面授权（3.3）与 `VOICE_CAPABILITY` 默认值的产品决定（3.4）。这两项不应挡住已完成的实现归档，也不应被静默当成完成。

## What Changes

- 把 3.3、3.4 从 `enable-voice-opt-in` 拆出，单独跟踪；实现本身的变更可以归档。
- 3.3：拿到书面授权或换成有授权/自录音色，并把授权、参考音哈希、适用范围归档到 `operations/content-governance/`。
- 3.4：在 3.3、最终音色复测、单路准入与回退演练都满足后，再决定是否把默认值改为 `local`。在此之前，默认保持 `off`，MVP 只在演示实例显式设 `local`。
- 当前接受的风险边界见 `operations/content-governance/internal-demo-voice-20261128.md`：仅内部演示、不传播录屏、链接短开。

## Capabilities

### New Capabilities

（无）

### Modified Capabilities

（无。本变更只跟踪授权与默认值决定；真正改默认值时会另立实现变更并修改 `voice-capability` 规格。）

## Impact

- 文档：`operations/content-governance/`、部署运行手册、`enable-voice-opt-in` 的归档记录。
- 无代码改动；不改任何 `FEATURE_*` 或 `VOICE_CAPABILITY` 默认值。

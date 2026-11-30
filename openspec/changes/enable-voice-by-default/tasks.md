# Tasks

## 1. 改动与留痕

- [x] 1.1 gateway 未设置 `VOICE_CAPABILITY` 时回落 `local`；验证：`go build ./...` 通过。
- [x] 1.2 决定记录 `operations/content-governance/voice-default-on-20261130.md`，含决定人、风险、豁免范围与回退方式。
- [x] 1.3 规格 delta 把「默认关闭」改为「默认 local」。

## 2. 运行时验证（需要本机依赖）

- [x] 2.1 不设 `VOICE_CAPABILITY` 起 gateway，创建会话后读取 `voice_capability=local`；验证：curl 输出 `voice_capability=local`。
- [x] 2.2 回退演练：设 `VOICE_CAPABILITY=off` 重启，同一会话读取变 `text_only=true`，`text_only=false` 返回 409；验证：两次 curl 对比——off 时会话 `voice_capability=off`、`text_only=true`，PATCH `text_only=false` 返回 409 `capability_unavailable`。
- [x] 2.3 TTS 不在跑时点「开启声音」的表现符合降级：有文字说明、不静默假成功；验证：浏览器观察一次。
  > 2026-11-30 首次实测未通过（静默），当天修复。修后：tts 停着时 1 秒内出现「这轮没有声音，文字在上方。」且不尝试播放；tts 正常时不出现该提示并正常播放。详见 `docs/handover/CP6-voice-unavailable-silent-问题卡.md`。

## 3. 收口

- [x] 3.1 更新 `docs/acceptance/CP3-*` 里「默认仍为 off」的过时表述。
- [x] 3.2 在 `open-voice-gate` 里记一笔：默认值决定已由负责人做出，2.1 前置被豁免，3.3 仍算未完成。

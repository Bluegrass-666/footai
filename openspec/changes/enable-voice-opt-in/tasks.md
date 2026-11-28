# Tasks

## 1. 网关能力开关

- [x] 1.1 新增 `VOICE_CAPABILITY=off|stub|local`，未设置视为 `off`，非法值拒绝启动；验证：单测覆盖三档与非法值。
- [x] 1.2 `off` 时拒绝 `text_only=false`（409 `capability_unavailable`），会话读取一律呈现 `text_only=true`；验证：单测覆盖写入与读取两条。
- [x] 1.3 会话响应增加 `voice_capability` 字段；验证：契约登记且 `check-contracts` 通过。

## 2. 前端开关

- [x] 2.1 房间页增加声音开关，随 `voice_capability` 显示或禁用；验证：`SessionInfo` 解析测试覆盖 off/local；开关出现与否在浏览器人工确认（页面级 widget 测试未覆盖）。
- [x] 2.2 切换带 `expected_version`，冲突时提示重读；验证：复用既有 `_patchControls` 的 409 分支（重读会话），本轮未新增页面级测试。
- [x] 2.3 关回仅文字后，`AskPanel` 立即停止发声并清空队列；验证：widget 测试断言停止。

## 3. 验收（开闸前置）

- [x] 3.1 真实模型回答（`COMPANION_LLM_MODE=live`）下复测 10 次：文字→首声 p50 ≤ 3000ms；验证：报告含 10 行原始数据（`docs/acceptance/CP3-voice-real-20261128.md`，p50 1609ms，9/10 有声）。
- [x] 3.2 段间停顿实听：两段衔接不突兀、不吞字；验证：人工结论写进报告（3 段「现在什么情况」可接受，2026-11-28）。
- [ ] 3.3 授权书面依据归档到 `operations/content-governance/`；验证：文件存在并注明适用范围。
- [ ] 3.4 三项齐备后才把环境变量调成 `local`；验证：变更记录里写明开启时间与环境。

## 4. 回退演练

- [x] 4.1 把能力改回 `off`，确认新请求 409、既有会话读取为仅文字、无音频事件；验证：演练记录。

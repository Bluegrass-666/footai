# Tasks

## 1. tts 租约

- [x] 1.1 `Server` 增加部署级租约（会话、截止时间、15 秒 TTL），资格通过后、入队前判定；验证：单测覆盖首会话放行、同会话多段放行、第二会话 `409 voice_in_use`。
- [x] 1.2 租约过期后可被另一会话接管；验证：注入时钟推进 15 秒后断言放行。
- [x] 1.3 准入拒绝不建任务、不占队列、不增失败计数；验证：单测断言 Store 无条目、失败计数不变。

## 2. companion 与合同

- [x] 2.1 ttsclient 识别 `409 voice_in_use` 为 `ErrVoiceInUse`；验证：httptest 覆盖 409 的两种 code。
- [x] 2.2 `speak()` 遇到 `ErrVoiceInUse` 停止本回合剩余段，不计失败、不进冷却，发 `session.degraded` 原因 `voice_in_use`；验证：单测断言失败计数与事件。
- [x] 2.3 事件流遇到 `voice_in_use` 提前收尾；验证：单测或复用收尾条件测试。

## 3. 用户端

- [x] 3.1 `AskPanel` 收到 `voice_in_use` 时显示「另一位正在使用声音，本句只有文字」，正文与输入不受影响；验证：widget 测试断言状态行。
- [x] 3.2 同一状态不重复弹窗、不覆盖正在播报的文本；验证：widget 测试。

## 4. 验收与文档

- [x] 4.1 两个真实会话并发：A 出声，B 收到仅文字与状态行；租约过期后 B 可出声；验证：接口脚本 + 浏览器截图。
- [x] 4.2 `services/tts/README.md` 与 CP3 施工设计补 `voice_in_use` 与单路约束；验证：文档评审。
- [x] 4.3 `go test ./services/tts/... ./services/companion/...`、`flutter test`、`openspec validate --strict` 全绿。

## Workflow follow-up

- 与 `wire-playback-interrupt` 一起归档；归档前重跑 `acceptance.ps1 -Stage CP3`。

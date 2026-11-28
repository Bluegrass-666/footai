# Tasks

## 1. 用户端播放上报

- [x] 1.1 新增 `DIRECTOR_BASE_URL` 与 `PlaybackReporter`（HTTP 实现 + 空实现），支持 `GET /v1/playback/{session_id}`、`POST armed/playing/ended/stopped`；验证：Dart 单测覆盖 200、409 与不可达三种响应。
- [x] 1.2 扩展 `AudioSink`/`AudioPlayer` 的 `onPlaying` 与 `onHidden` 回调，Web 与 Stub 实现同步；停止原因由面板映射；验证：`flutter test` 覆盖可见性停止只触发一次。
- [x] 1.3 `AskPanel` 在开始播放前读 director，`armed`/`playing`/`ended` 按设计时点上报；director 不可达、`blocked` 或 `armed` 被 409 拒绝时不播放；验证：widget 测试用假 reporter 断言“不发 play、文字保留”。
- [x] 1.4 停止、关闭声音、切后台、结束本场四条路径先本地静音再上报 `stopped`，原因分别为 `user_stop`/`voice_off`/`hidden`/`session_ended`；验证：widget 测试断言四条路径的上报与队列清空。
- [x] 1.5 关闭声音后立即停止播放并上报，不等下一段事件；验证：复用 `ask_panel_test.dart` 的开关用例，断言 reporter 收到 `stopped(voice_off)`。

## 2. director 侧可断言

- [x] 2.1 用捕获式 `Publisher` 补单测：`armed/playing/ended/stopped` 四次迁移各产生一条 `playback.changed`，含状态与原因；验证：`go test ./services/director/...`。
- [x] 2.2 复核 `409 stale_control_version` 与非法迁移不会改变现状；验证：既有 `state_test.go` 覆盖，必要时补一条带控制版本的用例。
- [x] 2.3 在 `services/director/README.md` 的合同段补一句“CP3 内 `playback.changed` 只写结构化日志，用户可见送达属 55 号”；验证：文档评审。
- [x] 2.4 director 挂上既有 CORS 中间件，允许用户端跨源读取与上报；验证：带 `Origin: http://127.0.0.1:5173` 的 GET 返回 `Access-Control-Allow-Origin`，浏览器可完成 `armed`。

## 3. 场景与人工验收

- [x] 3.1 新增 `docs/acceptance/CP3-playback-interrupt-YYYYMMDD.md` 模板：播放中停止、切后台、结束本场三条路径，每条的本地静音时刻与 3 秒内 `GET /v1/playback` 结果；验证：文件存在且三行可填。
- [x] 3.2 在真实浏览器跑 V3：3 段回答播放中点停止，记录 200ms 内无声与 director 的 `stopped`；验证：报告中含命令、时间与截图。
- [x] 3.3 停掉 director 再请求一段音频，验证不出声、文字保留；验证：报告含 director 不可达时的界面与网络证据。
- [x] 3.4 更新 CP3 施工设计 §2.3（事件送达）、§6（播放前复核的实际范围）、§10（V3 场景）；验证：三节文字与实现一致。

## 4. 集成检查

- [x] 4.1 `flutter test`、`go test ./services/director/...`、`openspec validate --strict wire-playback-interrupt` 全绿；验证：命令输出与退出码。
- [x] 4.2 走一遍默认关闭路径：`VOICE_CAPABILITY` 未设置时，任何阶段都不发 playback 上报；验证：网络面板无 `/v1/playback` 请求。

## Workflow follow-up

- 归档前由负责人复核“失败关闭”与“`playback.changed` 不进回合 SSE”两项取舍。
- 归档后把 `audio-playback` 的 delta 合入主规格。

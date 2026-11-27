# Tasks

## 1. 契约与词汇

- [x] 1.1 在 `packages/contracts/openapi/openapi.yaml` 登记 `POST /v1/speech`、`GET /v1/speech/{id}/audio` 与 `GET /v1/playback/{session_id}`，升次版本；验证：`pwsh scripts/check-contracts.ps1` 通过且业务路径数增加。
- [x] 1.2 在 `packages/contracts/events/events.md` 登记 `audio.ready`、`playback.changed`，各写用户后果、附带状态与"不得怎样"；验证：事件总数 27 → 29，`check-contracts` 通过。
- [x] 1.3 在 `packages/contracts/domain/glossary.md` 补「语音包」「播放资格」「播放状态」三条，含"不是什么"；验证：三处词汇一致检查通过。
- [x] 1.4 登记错误码 `speech_not_eligible`、`speech_too_long`、`speech_timeout`、`speech_failed`；验证：`check-contracts` 的错误码断言覆盖新增四条。

## 2. services/tts

- [x] 2.1 新建 `services/tts` 骨架：8087、`TTS_MODE=off|stub|local`（非法值退出码 2）、三端点健康、统一 JSON 日志；验证：`go build ./services/tts/...` 与 `/version` 返回服务名、版本、`features`。
- [x] 2.2 实现内存音频 store：`speech_id` 索引、120 秒 TTL、容量上限、作废接口；验证：单测覆盖过期、作废、重复读取返回 `410`。
- [x] 2.3 实现 `stub` 合成：按字数换算时长生成 24kHz/16bit 单声道静音 PCM，响应带 `mode=stub`；验证：单测断言时长误差 ±20%，波形全零。
- [x] 2.4 实现 `POST /v1/speech` 校验：`voice_policy=text_only`、会话结束、版本不一致、超长、重复请求五条分支；验证：表驱动单测覆盖 409/410/502 与幂等返回同一 `speech_id`。
- [x] 2.5 实现硬超时与队列上限（3 秒、上限 4），满载快速失败并计数连续失败；验证：单测注入慢合成，断言 `504` 与不排队。
- [x] 2.6 写 `services/tts/README.md` 四段（目的/合同/场景验收/运行入口）；验证：四段齐全。

## 3. companion 触发与事件

- [x] 3.1 在 `reply.ready` 之后触发合成：等级资格核对通过才请求，`TTS_MODE=off` 时整段不可达；验证：单测断言 off 模式零请求、text_only 会话零请求。
- [x] 3.2 合成就绪后按规则发 `audio.ready`（含 `speech_id`、时长、过期时刻、`mode`），取消或结束的回合不发；验证：单测 + SSE 断言事件顺序与取消后不发。
- [x] 3.3 回合取消、会话结束、版本变化时作废对应 `speech_id`；验证：单测断言作废后音频读取 410。
- [x] 3.4 复用 CP1 的事件补发机制，保证迟到订阅能拿到 `audio.ready`；验证：单测覆盖订阅晚于事件的情况。

## 4. director 播放状态

- [x] 4.1 新建 `services/director/internal/playback` 状态机（`idle/armed/playing/stopped/ended/blocked`）与非法迁移拒绝；验证：表驱动单测覆盖六个状态与 `stopped`/`ended` 区分。
- [x] 4.2 提供状态迁移入口与读取端点，迁移需带 `session_id`、`turn_id`、`control_version`；验证：单测覆盖过期版本拒绝与 `403` 共享显示拒绝。
- [x] 4.3 状态变化时发 `playback.changed`（含状态与原因类别，不含正文）；验证：单测断言事件负载字段。

## 5. 前端播放器

- [x] 5.1 新建 `lib/ask/audio_player.dart`：单实例、`play(url)`、`stop()` 先本地静音；验证：`flutter test` 覆盖 stop 幂等与重复 play 只保留一个实例。
- [x] 5.2 在 `ask_panel.dart` 接入 `audio.ready`，正文不因播放隐藏，状态行显示"正在说话/已静音"；验证：widget 测试断言两种状态文案与正文可见。
- [x] 5.3 共享显示与页面不可见：`voiceAllowed=false` 时不发起播放；web 播放器在页面隐藏时停；验证：widget 测试 + `CP3-manual-check.md` 第 2 项。
- [x] 5.4 停止与结束先本地静音，再走既有的回合取消与结束路径；director 播放状态上报随真实播放推迟到 CP3b；验证：widget 测试断言 `stop()` 先于取消。

## 6. 门禁与证据

- [x] 6.1 新建 `scripts/companion-tts-scenario.ps1`，实现 ct1（仅文字会话零音频请求）、ct3（结束后音频 410）、ct6（共享显示 403）；验证：三例退出码 0。
- [x] 6.2 补 ct2（同一 `turn_id` 三次合成只生成一个）、ct5（tts 不可达时回合仍出文字、不重试超过一次）；验证：两例退出码 0 且断言重试次数。
- [x] 6.3 `acceptance.ps1` 的 CP3 段接入上述脚本与契约检查；验证：`pwsh scripts/acceptance.ps1 -Stage CP3 -ProductDocsRoot product\docs` 通过并生成报告。
- [x] 6.4 写 `docs/acceptance/CP3-manual-check.md`（共享显示不出声、正文常驻、声音开关不可用三项；听感与打断明确标注属 CP3b）；验证：三项有结论与截图。

## 7. 收尾

- [x] 7.1 `.env.example` 增加 `TTS_MODE` 与 `TTS_ADDR`，默认 `off`、`127.0.0.1:8087`；验证：`check-defaults` 阻断 0。
- [x] 7.2 更新 `services/tts/README.md` 与根 `README.md` 的服务清单；验证：端口表与服务列表一致。

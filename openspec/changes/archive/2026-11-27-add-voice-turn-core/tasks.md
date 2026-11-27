# Tasks

> 前四组已在本次补登记之前完成，逐条附证据。第五、六组是真正的实现工作，第七组是补漏。未标完成的条目，本轮没有交付。

## 1. 契约与术语

- [x] 1.1 契约升到 1.4.0 并登记六条 `/v1/voice-turns*` 路径与结构；验证：`pwsh scripts/check-contracts.ps1` 全绿（19/19，契约版本项显示 1.4.0）
- [x] 1.2 事件清单新增 `voice.capture_changed`、`voice.transcript_final`、`voice.transcript_uncertain`、`voice.cancelled`、`voice.degraded`；验证：同一脚本「十八个事件齐全 18/18」
- [x] 1.3 `glossary.md` 新增「语音回合」「音频分段」「采集状态」，并写明 `session_id` 与路径的关系；验证：同一脚本「22 条契约术语齐全」

## 2. 数据库

- [x] 2.1 新增迁移 `0013_voice_turns.sql`（`app.voice_turns`、`app.voice_segments`，不存音频与文本）；验证：已有库 `docker compose run --rm migrate` 成功，且在新库 `vp1_empty_check` 上从 0001 跑到 0013 成功、两表存在
- [x] 2.2 修正 `app.watch_sessions.text_only` 的注释，说明它只约束输出；验证：迁移中的 `COMMENT ON COLUMN` 执行无错，字段取值未改

## 3. 服务端

- [x] 3.1 新建 `services/voice`（8086）：六条路由、回合状态机、分段校验、桩识别、后台清理；验证：`go build ./... && go vet ./... && go test ./...` 全部通过
- [x] 3.2 取消优先级与场次结束守卫写进 SQL 条件（`Complete` 带 `state = 'sealing'`；`AddSegment`/`Seal` 持锁后复查场次状态）；验证：`pwsh scripts/voice-scenario.ps1 -Case vp2` 11/11 通过，含「V8 本场结束后迟到帧被拒」
- [x] 3.3 注册到 `go.work` 与 `gokit/config` 端口表；验证：`go build ./...` 在服务目录通过，`/healthz` 在场景脚本中就绪

## 4. 验收门禁

- [x] 4.1 `acceptance.ps1` 支持 `-Stage VP1`、`-Stage VP2`，并能给场景脚本传参数；验证：`-Stage VP1` 与 `-Stage VP2` 各返回 4 通过 0 失败，报告落 `docs/acceptance/`
- [x] 4.2 新增 `scripts/voice-scenario.ps1`（`-Case vp1|vp2`）；验证：vp1 10/10、vp2 11/11 通过
- [x] 4.3 新增 `docs/acceptance/voice-manual-check.md`，覆盖脚本测不到的浏览器项；验证：文件存在且逐条可执行

## 5. 浏览器采集与 VAD（未开始）

- [x] 5.1 `web/voice_capture.js` 用 `getUserMedia` 取得单一麦克风轨道，并用 AudioWorklet 输出原始帧；验证：headless Chrome 假设备跑通，设备采样率 48000、帧数 105、首帧 640 字节（见 `docs/acceptance/VP2-VAD-20261127.md` 条件 A）
- [x] 5.2 重采样到单声道 16 kHz、20 毫秒一帧，并只在确认起始后回调；验证：条件 A/B 首帧 640 字节、偏移从 0 开始，确认起始前没有任何帧外发，静音 1200 毫秒自动封口（`docs/acceptance/VP2-VAD-20261127.md`）
- [x] 5.3 VAD 输出五态（`silence`/`speech_candidate`/`speech_active`/`end_candidate`/`uncertain`）与 `vad_profile: v1` 初值；验证：`node apps/companion_client/web/voice_capture_vad_test.js` 8/8 通过（五态全覆盖），麦克风路径另见观察记录条件 A–C；真机噪声未验
- [x] 5.4 `lib/voice/capture.dart` 与 `lib/voice/voice_turn.dart` 封装状态机、上传、取消；验证：`flutter test` 8/8 通过，含「取消后不再发帧」「排队中的帧取消后被丢弃」。**实现差异**：取消用「本地 cancelled 标志 + 服务端 cancel 接口」，未用 `AbortController`（`package:http` 无 signal 支持）；行为等价，且在途请求由服务端取消优先保证

## 6. 客户端接入与人工验收（未开始）

- [x] 6.1 房间页加语音入口、八个状态文案与文字替代；改掉 `main.dart` 与 README 里"不请求麦克风"的表述；验证：`flutter test test/voice_panel_test.dart` 证明渲染时零请求、许可被拒时零帧；`flutter analyze` 无问题
- [x] 6.2 按 `voice-manual-check.md` 执行 V1、V2、V3、V6、V10、V11 并截图；验证：`docs/acceptance/shots/` 七张截图，记录见 `docs/acceptance/VP2-manual-20261127.md`；V12 本轮不适用。执行中发现并修掉"许可被拒文案不对"与"入口被底部操作条遮挡"两个问题
- [x] 6.3 在 `CORS_ALLOWED_ORIGINS` 中补入实际 Flutter web 开发来源；验证：`.env.example` 含 5173；实测 `Origin: http://localhost:5173` 回显允许、预检 OPTIONS 返回 204、陌生来源无 `Access-Control-Allow-Origin`

## 7. 补漏与收尾

- [x] 7.1 把三个新术语补进产品文档「附录A」与 `CONTEXT.md`，与 `glossary.md` 同批一致；验证：`check-contracts.ps1` 的三处词汇项通过（19/19），且三处均能检索到「语音回合」
- [x] 7.2 写 `docs/handover/VP1.md` 与 `docs/handover/VP2.md`，记录契约版本、已跑情境、参数假设、已知限制与清理策略；验证：两份文件存在且引用本变更名 `add-voice-turn-core`

## Workflow follow-up

- VP2 人工项通过后再归档本变更。
- 归档后确认 `openspec/specs/voice-turn/spec.md` 已生成，且 `stage-acceptance` 的修改已合入主 spec。

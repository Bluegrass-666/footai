# VP1 交接记录：语音回合与许可边界

> 结论：**服务端成立**；浏览器未接，界面上还没有语音入口。
> 变更：`add-voice-turn-core`（OpenSpec）｜ 记录日期：2026-11-27 ｜ 记录人：施工方（AI 协作）｜ 复核人：待指定

## 交付

- 契约 1.4.0：新增 `POST /v1/voice-turns`、`/{id}/start`、`/{id}/frames`、`/{id}/seal`、`/{id}/cancel` 与 `GET /v1/voice-turns/{id}`。本阶段**不注册** `/adopt`，请求返回 404。
- 迁移 `0013`：`app.voice_turns`（回合状态与操作去重键）、`app.voice_segments`（序号、偏移、时长、格式版本）。不存音频字节，不存转写文本。
- `services/voice`（8086）：回合状态机、分段校验、桩识别、后台清理，已登记进 `go.work` 与 `gokit/config` 端口表。
- 事件清单新增五条 `voice.*`；术语表新增「语音回合」「音频分段」「采集状态」，并在「附录A」与 `CONTEXT.md` 同步登记。
- `scripts/voice-scenario.ps1`（`-Case vp1|vp2`）；`acceptance.ps1` 支持 `-Stage VP1`、`-Stage VP2`。

## 门禁结果

- `pwsh scripts/check-contracts.ps1`：通过 19 / 失败 0（契约版本项显示 1.4.0，事件 18/18）。
- `pwsh scripts/acceptance.ps1 -Stage VP1 -ProductDocsRoot <产品文档根>`：通过 4 / 失败 0 / 未实现 0 / 未配置 0。
- `pwsh scripts/voice-scenario.ps1 -Case vp1`：通过 10 / 失败 0。
- `go build ./... && go vet ./... && go test ./...`（服务目录）：通过。
- 迁移在已有库与新建空库各跑一次；空库从 0001 跑到 0013，两表存在。

## 参数假设（可调，均需版本化）

- 音频：单声道、16 kHz、`pcm_s16le`、20 毫秒一帧（640 字节）、最长 30 秒、静音 1.8 秒封口、在途上限 150 帧。
- 回合 TTL 5 分钟，过期后 `start` 直接失败。
- 识别桩由 `VOICE_ASR_MODE` 决定：`final_fixed`（默认，固定一句）、`uncertain`（返回不确定）、`off`（模拟不可用）。

## 未做与边界

- **无真实识别**：桩与真实现共享 `asr.Recognizer` 边界，接供应商时调用方不用改。
- **无 `/adopt`**：用户采用、编辑后发送与流式临时文本都没有，属下一阶段。
- **无声音输出**：TTS 在 50 号；`voice.interrupted` 只登记，不驱动播放控制。
- **无 WebSocket**：音频走 HTTP 分段，实时事件走响应体，未接 55 号。
- **客户端未接**：`main.dart` 仍写着"不请求麦克风"，界面没有语音入口，V1–V3 只能在浏览器里补验。

## 清理策略

- 回合终止（`review`/`uncertain`/`cancelled`/`failed`/`expired`）后 60 秒删除该回合分段。
- 回合元数据保留 24 小时后删除，用于幂等与排障。
- 取消立即删除该回合分段；会话结束或删除时，回合随 `ON DELETE CASCADE` 一并清理。
- 本场在回合进行中被结束时，`AddSegment`/`Seal` 会先复查场次状态并把回合作废，迟到帧被拒。

## 已知限制

- 桩返回的文本是固定句，不能用于评估识别质量。
- 会话活动性在创建时校验一次，之后每帧复查一次；复查成本低但依赖数据库可用性。
- `app.watch_sessions.text_only` 的注释已改为"仅约束输出"，字段取值未动。

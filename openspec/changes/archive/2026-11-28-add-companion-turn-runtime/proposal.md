# Proposal

## Why

用户现在能说话，也能采用那段文字，但采用之后什么都不发生：全仓没有一行 LLM 调用，`services/companion` 只有 `/healthz`、`/readyz`、`/version` 三个端点，房间页没有输入框。"陪看"在产品定义里是核心能力，在代码里是空的。

本轮要把"用户说一句话、拿到一句可信回答、随时能停"这条链路建起来，并且先建责任链再建生成能力：控制优先于事实，事实优先于表达，表达优先于媒介。CP3（语音合成与播放）不在本变更内。

## What Changes

- `services/companion` 从健康检查空壳变成回合运行时：建立回合、裁决、取消、状态查询、SSE 事件。
- 新增确定性任务分类与回应计划：控制命令、事实查询、待确认/冲突、情绪、风险五类；只有事实查询交给模型组织语言，其余用固定文案。
- 生成前设五道检查（控制、事实、关系、安全、长度），前一道不过不看后一道；解析失败不回退为相信原文。
- `services/facts` 新增只读投影端点，暴露三个槽位的已确认与待确认状态；候选只给槽位名和原因，不给内容。
- 房间页新增文字提问入口；采用语音后，用户确认/编辑过的文字可以预填并提交。
- 采用语义放宽：服务端仍然不保存转写文本，但客户端可以把用户确认后的文字提交给问答入口，且 MUST NOT 自动提交。
- 契约升到 `1.6.0`，新增迁移 `0017_companion_turns.sql`，门禁新增 `CP1`/`CP2`/`CP3` 三个阶段。
- 修复既有失效点：`scripts/voice-scenario.ps1` 仍断言 adopt 必须 404，实际已返回 409。

## Capabilities

### New Capabilities

- `companion-turn`: 陪看回合的生命周期。建立与幂等、十态状态机、控制版本门禁、四种取消来源、事实快照版本比对、呈现前二次核对、不保存回复原文。
- `companion-reply`: 一条回合里"说不说、说什么、说多长"。任务分类、回应计划、事实/关系/安全/长度四道输出门、文字呈现与降级、表达预算。

### Modified Capabilities

- `fact-projection`: 新增会话范围的 companion 快照投影要求：只投影 `match_stage`/`goal_event`/`match_end` 三个槽位，候选与冲突槽位只暴露槽位名与原因，版本与账本位置 MUST 同源。
- `voice-turn`: 采用语义由"本轮 MUST NOT 提交问答"改为"可提交、MUST NOT 自动提交、服务端 MUST NOT 保存文本"。
- `session-lifecycle`: 控制变更 MUST 单调推进一个版本号，且该版本 MUST 作为在途工作（生成、合成、播放）的失效判据。
- `stage-acceptance`: `CP1`/`CP2`/`CP3` MUST 纳入 `scripts/acceptance.ps1` 的单一阶段入口，并与既有 D/VP 阶段共用报告格式。

## Impact

**代码**
- `services/companion`：`cmd/companion/main.go` 注册路由；新增 `internal/{turn,store,httpapi,gatewayclient,factsclient,plan,gate,llm}`。
- `services/facts`：`cmd/facts/main.go` 与 `internal/store` 新增 `GET /v1/matches/{id}/companion-snapshot`。
- `apps/companion_client`：`RoomPage` 接入 `AskPanel`；`voice_turn.dart`/`voice_panel.dart` 把采用后的文字交出去。
- `packages/contracts`：`openapi.yaml` 1.5.0 → 1.6.0，`events.md` 增四个事件，`domain/glossary.md` 增三条术语。
- `scripts`：新增 `companion-scenario.ps1`；改 `acceptance.ps1`、`check-contracts.ps1`、`voice-scenario.ps1`。

**数据**
- 新增 `app.companion_turns`（不含回复正文，只存类别、字数与摘要指纹）；不改既有表，`watch_sessions.text_only` 语义不变。

**依赖**
- 新增对外依赖：OpenAI 兼容模型供应商（默认 DeepSeek），用 `.env.example` 已有的 `MODEL_PROVIDER_BASE_URL`/`MODEL_PROVIDER_KEY`，另加 `COMPANION_LLM_MODE=stub|live`。
- 不新增 Go 或 Dart 第三方库；SSE 沿用 `packages/gokit` 既有能力。

**非范围**
- TTS 合成与播放、播放中打断、主动表达、WebSocket 长连接、关系记忆与人格深化、移动端。

**依据**
- 方案：`docs/5.AI Coding工程实践/50-陪看运行时、对话生成与TTS.md`
- 施工设计：`docs/5.AI Coding工程实践/50-陪看运行时、对话生成与TTS-施工设计.md`

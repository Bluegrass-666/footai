# Proposal

## Why

陪看场景里用户常常手不方便、戴耳机或身处嘈杂环境，语音能降低操作负担。但风险也集中在这里：默认开麦、后台收音、把环境声当命令、把临时文字当结论，任何一条发生都会伤害信任。当前系统没有任何语音能力，契约、事件与验收门禁里也没有语音的位置，所以现在补上一条最小、可停止、可解释的语音输入链路。

本变更同时修正一次流程偏差：服务端实现先于规格完成，本次提案按实际状态如实登记，未完成部分留给 apply。

## What Changes

- 新增 `services/voice` 服务（端口 8086）与六条 `/v1/voice-turns` 路径：创建协商、开始、上传分段、封口、取消、读取状态。
- 契约从 1.3.0 升到 1.4.0，新增语音路径与结构；事件清单新增五条 `voice.*`。
- 新增迁移 `0013_voice_turns.sql`：保存回合元数据与分段技术摘要，不保存音频字节，不保存转写文本。
- 术语表新增「语音回合」「音频分段」「采集状态」，并把「本场会话」的字段命名（`session_id`）写清楚。
- 识别用桩实现，由 `VOICE_ASR_MODE` 决定行为（`final_fixed` / `uncertain` / `off`），不接任何供应商。
- 验收门禁新增 `VP1`、`VP2` 两个阶段与 `scripts/voice-scenario.ps1`；浏览器部分另有人工清单。
- 浏览器录音与 VAD（`web/voice_capture.js`、`lib/voice/*`）尚未实现，列为 apply 阶段任务。

## Capabilities

### New Capabilities

- `voice-turn`: 语音回合的许可边界、采集状态、分段顺序、取消优先级与转写候选状态；定义"什么时候可以接收声音""什么时候必须停"以及"哪段文字可以被采用"。

### Modified Capabilities

- `stage-acceptance`: 阶段集合从 D 系列扩展到包含 VP 系列；同一套单一入口、报告命名与失败不可静默的规则适用于语音阶段。

## Impact

- 代码：新增 `services/voice/**`；`packages/gokit/config` 增加服务端口；`go.work` 增加模块。
- 契约：`packages/contracts/openapi/openapi.yaml` 1.3.0 → 1.4.0；`packages/contracts/events/events.md` 新增 5 条；`packages/contracts/domain/glossary.md` 新增 3 条。
- 数据库：新增迁移 `0013`，两张表 `app.voice_turns`、`app.voice_segments`。
- 脚本与验收：`scripts/acceptance.ps1` 增加 `VP1`/`VP2`；新增 `scripts/voice-scenario.ps1`；`docs/acceptance` 新增报告与人工清单。
- 未触及：声音输出（50 号）、WebSocket 传音频（55 号）、多端录音（53 号）。

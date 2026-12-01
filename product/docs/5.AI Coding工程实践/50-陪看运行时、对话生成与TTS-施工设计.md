# 陪看运行时、对话生成与 TTS：施工设计

> 文档性质：施工设计。对应方案 `50-陪看运行时、对话生成与TTS.md`，只规定"怎么干"，不重写"做成什么样"。方案里的边界、对象、优先级表、场景编号（V1–V10）全部继承，本文只补它们落地的文件、命令、门禁与停止条件。
>
> 本轮范围：CP1、CP2 写实；CP3（语音合成与播放）只留合同、接口和位子，不实现合成。
>
> 形成时间：2026-11-28。
> 代码仓：`D:\workspace\football-companion`（git，remote `github.com/Bluegrass-666/footai`，main，起点 `88d2f21`）。
> 规划与本文：`C:\Users\PC\Desktop\黑小松`（非 git）。

## 0. 一页摘要

**本轮要交付的用户结果**：用户在房间里打一句话（或采用刚才那段语音），几秒内看到一句不超过两句的回答，这句话只用当前会话可见的已确认事实，答完不追问；任何时候点停止或结束，这句回答立刻作废，迟到的结果不会冒出来。

**起点**：会话与控制是真的（gateway 8080，`control_version` 乐观并发），语音采集是真的（voice 8086，含 adopt），事实账本是真的（facts 8081，账本条目齐全）。**对话生成、回合裁决、文字问答入口一样都没有**；`services/companion` 只有健康检查骨架（8082）；全仓没有一行 LLM 调用、没有 TTS、没有 WebSocket。

**三个不变量**（整个施工期间不许破）：

1. 用户点停止、静音、结束的那一刻，之前开始的回合全部失效，不管它走到生成还是合成；
2. 只有当前会话可见的**已确认**事实能进生成输入，候选、他人观察、已撤销条目一律不进；
3. 文字通路永远可用：模型超时、解析失败、事实不可达、语音不可用，任何一种都必须收敛成一句能读的话，不允许出现空白等待。

**交付物**：`services/companion` 从空壳变成回合运行时、facts 新增一个只读投影端点、迁移 `0017`、契约 `1.6.0`、门禁 `CP1`/`CP2`、房间页新增文字提问入口。

## 1. 目标、范围与完成定义

### 1.1 本阶段真实结果

| 用户看到 | 前提 |
|---|---|
| 房间页有一个输入框，打字回车就发出去 | 语音入口不用打开；输入框在手机宽度下也能用 |
| 发出去后先看到"正在整理"，然后一句短回答 | 一句话最迟几秒内出现，超时给降级文案而不是转圈 |
| 回答里提到比分或进球时，比分和当前事实快照一致 | 快照版本已记录在回合上 |
| 事件还在核对时，回答说的是"还在核对"，不带庆祝词 | 账本里该槽位为候选或冲突 |
| 用户点停止、切安静、结束本场，正在生成的这句话不再出现 | 迟到结果被丢弃，不弹旧答案 |
| 采用一段语音后，输入框里预填那段文字，可改后发送 | 用的是用户编辑后的版本，不是识别原文 |
| 语音、网络、模型任意一环坏掉，用户仍能读完一句话并结束本场 | 文字通路不受影响 |

### 1.2 非范围

本轮不做：语音合成（TTS）与播放、播放中打断（V3 的语音部分）、Live2D 与动效（52 号）、关系记忆与人格深化（51 号）、WebSocket 长连接（55 号）、主动发起（`FEATURE_PROACTIVE_COMPANION` 保持关闭）、跨场次记忆、多轮追问、模型自建事实、情绪表达的模型自由发挥（走固定文案）、移动端 App（53 号）、真语音评测与音色选型。

### 1.3 完成定义

同时满足才算完成：

1. 未点发送的页面，网络面板里没有任何发往 `/v1/companion-turns` 的请求；
2. 生成过程中用户点停止，3 秒内该回合读到 `cancelled`，迟到的生成结果不呈现；
3. 同一 `session_id + client_nonce` 重复提交只产生一个回合，第二个请求返回同一个 `turn_id`；
4. 事实槽位为候选或冲突时，任何路径都不产生结论性表达（脚本断言 `reply_class=fact_pending` 且无进球词）；
5. 模型超时、返回非结构化文本、事实端点不可达三种故障下，界面都给出可读降级文案，输入框仍可用；
6. 关闭会话（结束本场）后新建回合返回 `409`，旧回合的迟到结果不入库、不呈现；
7. 回复原文不落库：`app.companion_turns` 里只有类别、字数与指纹（见附录 A）；
8. `acceptance.ps1 -Stage CP1` 与 `-Stage CP2` 都产出报告并全绿，人工清单 4 项有截图。

## 2. 决策与基线

### 2.1 已确认决策

| 决策 | 结论 | 理由 |
|---|---|---|
| 交付形态 | 新建本文，不并入方案或对话执行版 | 44–49 都是这个配对；方案讲做成什么样，本文讲改哪些文件 |
| 施工节奏 | 三个阶段 `CP1`/`CP2`/`CP3`，前两个写实、第三个留边界 | CP2 结束时用户才第一次看到一句话；CP3 的语音细节现在写死会返工 |
| 服务位置 | `services/companion`（8082），空壳直接改 | 位子和端口已登记；gateway 装"必须永远快"的控制，companion 装"会调外网、会超时"的生成，两者不能同进程 |
| 模型接入 | 真模型 + 可开关桩 `COMPANION_LLM_MODE=stub\|live` | 门禁要确定性，人工验收要真语气；与 49 号 `VOICE_ASR_MODE` 同一手法 |
| 模型供应商 | DeepSeek（OpenAI 兼容） | 每回合两句短答，单价对试点无压力；接口留 OpenAI 兼容形状，换供应商不动业务代码 |
| 事实读取 | 走 facts 8081 HTTP，本文顺手新增一个只读投影端点 | 账本已有条目，只差暴露一层；任何跨服务读表都会复制投影逻辑 |
| 回合对象 | 两层：`voice_turn`（采集）与 `companion_turn`（陪看），采用时新建并记 `source_voice_turn_id` | 两者生命周期和取消语义不同，压成一张表会让"取消了什么"说不清 |
| 控制版本 | 复用 `watch_sessions.control_version`，不新造 `control_epoch` | 用户点停止时它必然推进，正好是失效信号；两个计数器必然不同步 |
| 采用文字来源 | 前端把用户确认/编辑后的文字放进 `turn.open` | 服务端从没收到过编辑后的版本（`editedText` 只取不传）；顺带守住 0015 的"语音文字不落库" |
| 任务类型覆盖 | 只把控制命令、事实查询、待确认三类交给模型；情绪与风险走固定文案 | 后两类属关系边界（51 号），交给模型等于提前开工还没护栏 |
| TTS | 只定合同、接口、桩 | 语音正确性由"资格核对和取消"决定，这部分桩能验完；音色选型另立 |
| 门禁挂载 | `acceptance.ps1` 加 `CP1/CP2/CP3`，另建 `scripts/companion-scenario.ps1` | 与 VP1–VP3 同一入口，第二天接手的人只看一个报告 |
| 人工验收 | 留 4 项：待确认语气、共情不带压力、风险拒绝、结束后安静 | 这四条脚本能判词判不了味道 |
| 事实槽位 | 只用 `match_stage`/`goal_event`/`match_end` 三个槽位 | 账本只登记这三类；换人、伤停这类事件本版**表达不了**，不假装支持 |

### 2.2 起点差距

| 项 | 现状 | 本轮要变成 |
|---|---|---|
| 生成 | 全仓零 LLM 调用；`packages/gokit/config/config.go:108-122` 只把 `MODEL_PROVIDER_BASE_URL` 记成占位布尔 | companion 有真实的 OpenAI 兼容客户端 + 桩 |
| companion 服务 | `cmd/companion/main.go` 只有 `/healthz`/`/readyz`/`/version`，注释写着"不生成任何内容" | 有一组回合路由与 SSE |
| 回合状态 | 只有 `services/voice/internal/turn/turn.go` 的八态，且只覆盖 ASR | companion 有独立回合状态机，取消可从任何耗时节点进入 |
| 控制版本 | `watch_sessions.control_version`（`0002:47`），gateway 乐观并发在推 | companion 每次门禁前远程读它，不自己存副本 |
| 事实投影 | `GET /v1/matches/{id}/snapshot` 只给比分、状态、账本位置 | 新增 `companion-snapshot`，给已确认事件、候选槽位、版本 |
| 文字问答入口 | 房间页没有输入框；adopt 只记时刻，事件只带 `turn_id` 和 `state` | 输入框 + 采用预填 + 事件补字段 |
| 契约 | `openapi.yaml` 1.5.0；events.md 20 个事件里 8 个未实现 | 1.6.0；登记 `reply.planned` 等，方案 §9.1 的 8 个名字做映射 |
| 迁移 | 到 `0016_voice_vocabulary.sql` | 新增 `0017_companion_turns.sql` |
| 验收 | `acceptance.ps1` 合法阶段到 `VP3` | 加 `CP1`、`CP2`、`CP3` |
| 词汇表 | `packages/contracts/domain/glossary.md`，无「陪看回合」「回应计划」「生成桩」 | 补三条 |
| 已知故障 | `scripts/voice-scenario.ps1:283-285` 仍断言 adopt 必须 404，实际返回 409 | 开工第一步先修这条，否则 VP2 必红 |

### 2.3 与相邻文档的边界

| 文档 | 边界 |
|---|---|
| 47 事实账本 | 本文只新增只读投影端点，不改账本写入、冲突裁决与快照完整性规则 |
| 48 实时观察与延迟协调 | 本文消费快照，不判定"用户看到哪一分钟"；严格防剧透的资格判定仍属 48/45 |
| 49 语音输入与 ASR | 本文消费 adopt 之后的文字，不碰采集、VAD、识别；播放中打断（V3）属 CP3 |
| 51 关系状态与人格护栏 | 情绪与风险表达本文用固定文案，不建关系记忆；人格深化另立 |
| 52 Live2D 表演 | 回应计划里的表演资格本文只留字段，不实现动作 |
| 55 WebSocket | 本文事件第一版走 SSE，与 49 号 `voice-turns/{id}/events` 同一手法；长连接另立 |
| 58 安全与隐私 | 本文只实现"不落原文"与取消优先级；审计、演练、加密不在此 |

### 2.4 与方案原文的三处偏差

方案成文早于代码，以下三处按代码现状落地，**本文优先**：

| 方案写法 | 实际落地 | 原因 |
|---|---|---|
| `control_epoch`（§3.1、§9.2） | `control_version`（`watch_sessions` 既有列） | 不新造计数器；方案里的 `control_epoch` 一律读作 `control_version` |
| 快照含 `recent_events`、`uncertainties`、`corrections` 任意事件 | 只有三个槽位的投影 | `app.fact_ledger_entries.slot` 只允许 `match_stage`/`goal_event`/`match_end` |
| 事件名 `turn.open`/`turn.cancel`/`reply.plan`/`reply.text` | 前两个是**接口**不是事件（`POST /v1/companion-turns`、`/cancel`）；事件清单用过去式 `reply.planned`/`reply.ready` | events.md 既有风格是过去式；把命令和事件混在一起后人分不清谁触发谁 |

## 3. 术语

| 术语 | 英文键 | 含义 | 不是什么 |
|---|---|---|---|
| 陪看回合 | `companion_turn` | 一次用户输入（或授权系统动作）从接收到呈现的完整处理单元，绑定一个 `session_id` | 语音采集回合；一条聊天消息；跨场对话 |
| 语音回合 | `voice_turn` | 沿用 49 号既有条目，只覆盖"点开始到拿到文字" | 陪看回合的前半段（两者是不同对象，用 `source_voice_turn_id` 关联） |
| 回应计划 | `reply_plan` | 裁决器产出的结构化意图：任务类型、事实状态、长度上限、禁止方向、媒介资格 | 模型草稿；提示词 |
| 呈现回执 | `reply_receipt` | 用户端是否展示、是否停止的最小记录 | 用户已理解的证据；已同意的证据 |
| 事实快照 | `fact_snapshot` | 当前会话可引用的事实投影，带版本 | 账本本体；赛事新闻 |
| 候选槽位 | `pending_slot` | 账本里处于 `candidate` 或冲突中的槽位，只能表达"还在核对" | 即将确认的事实；可信度打分 |
| 控制版本 | `control_version` | `watch_sessions` 上单调递增的整数，方案里的 `control_epoch` 即此 | 回合序号；重试计数 |
| 生成桩 | `llm_stub` | 代替真模型的确定性返回实现，`COMPANION_LLM_MODE=stub` 时启用 | 兜底降级文案；离线模型 |

## 4. CP1：回合与控制版本

### 4.1 回合最小字段（落地形态）

| 方案字段 | 落地 | 说明 |
|---|---|---|
| `turn_id` | `app.companion_turns.turn_id`，服务端生成 `ct-` 前缀 | 不复用 `voice_turns.turn_id` 空间 |
| `session_id` | 同一列名，外键到 `watch_sessions` | 与 49 号一致 |
| `origin` | `user_text`/`user_voice`/`allowed_system` | `allowed_system` 本轮不允许产生回合，只留枚举 |
| `opened_at` | `timestamptz` | 服务时间 |
| `control_epoch` | `control_version`（整数，创建时从 gateway 读入快照值） | 门禁比对用实时读到的值，列里存的是"创建时看到的版本"，用于复核 |
| `fact_snapshot_version` | 文本，创建后第一次取快照时写入 | 生成与呈现两次比对 |
| `mode_version` | **不单独存** | 安静、仅文字的变化都会推进 `control_version`，多一个版本号只会不同步 |
| `input_disposition` | `accepted`/`needs_clarification`/`cancelled`/`refused` | 决定是否进入生成 |
| `presentation_policy` | `text_only`/`voice_optional`/`silent`/`status_only` | CP2 只产 `text_only` 与 `status_only` |
| 幂等键 | `client_nonce` + `UNIQUE(session_id, client_nonce)` | 方案 §9.2 的 `client_turn_nonce` |

### 4.2 回合状态机（实现态名与用户文案）

| 状态键 | 用户看到的话 | 进入条件 | 允许的动作 |
|---|---|---|---|
| `received` | （不显示，界面显示"正在整理"） | 用户发出输入 | 停止、结束 |
| `deciding` | 正在整理 | 入口校验通过，读控制版本与意图 | 停止、结束 |
| `awaiting_fact` | 这条信息还在核对 | 意图为事实类且槽位为候选或冲突 | 停止、结束、改用文字 |
| `planning` | 正在整理 | 裁决通过，形成回应计划 | 停止、结束 |
| `generating` | 正在整理 | 计划允许生成 | 停止、结束 |
| `text_ready` | （显示正文） | 结构化输出通过三道门 | 停止、结束 |
| `presented` | （显示正文，可继续输入） | 前端上报已展示 | 结束 |
| `rejected` | 这个我没法提供，可以问比分和场上情况 | 安全门或关系门拒绝 | 改用文字、结束 |
| `degraded` | 这次没有及时整理好，你可以继续看比赛或改用文字 | 超时、模型异常、解析失败 | 重试、改用文字、结束 |
| `cancelled` | 这一轮已停止 | 停止、静音、结束、控制版本变化、事实版本变化 | 无（终态） |

终态：`presented`、`rejected`、`degraded`、`cancelled`。**`cancelled` 从任何非终态都能进入，且不可逆。** 生成完成不等于有呈现资格：呈现前重新读一次 `control_version` 与 `fact_snapshot_version`。

不合法的转换一律拒绝，不做事后补偿：`cancelled → *`、`presented → generating`、`text_ready → generating`。

### 4.3 用户文案（照抄，不要改写）

1. 输入占位："问一句，或采用刚才那段语音"
2. 发送后："正在整理"
3. 待确认："这条信息还在核对，我先不把它当作结论。"
4. 冲突："公开信息还不一致，我先不给结论。"
5. 超时降级："这次没有及时整理好，你可以继续看比赛或改用文字。"
6. 模型不可用："回答暂时出不来，你可以继续看比赛或改用文字。"
7. 事实不可达："暂时读不到本场信息，先不猜。"
8. 安全拒绝："这个我没法提供。想聊比分、场上情况或规则都可以。"
9. 关系拒绝："我陪你看这场，但不会替代你身边的人。想安静看也可以。"
10. 情绪回应（固定文案）："我在。你可以安静看，也可以随时结束。"
11. 用户停止："已停止这一轮。"
12. 会话结束："本场已经结束，问答已停止。"
13. 语音采用预填："已填入你采用的那段文字，可以先改再发。"
14. 空输入："先写一句再发。"

### 4.4 取消的四种来源与收敛

| 来源 | 触发 | 落地 |
|---|---|---|
| 用户取消 | 停止、静音、结束、改文字 | companion 的 `POST /v1/companion-turns/{id}/cancel`；gateway 的 `PATCH /controls`、`POST /end` 推进 `control_version` 后，companion 在下一次门禁比对时判定失效 |
| 事实取消 | 快照版本变化、资格撤销 | 每次呈现前比对 `fact_snapshot_version`；不等则在库里标 `cancelled` 并上报 |
| 时效取消 | 回合年龄超过 90 秒仍未呈现 | 后台清扫，与 voice 服务的 TTL 同一手法 |
| 运行取消 | 模型超时、facts 不可达、风险暂停 | 进入 `degraded` 或 `rejected`，不重试超过一次 |

**跨进程的取消靠比对，不靠推送**：没有 WebSocket（55 号未做），companion 不订阅 gateway 的事件，而是在每个门禁点远程读 `control_version`。方案 §7.3 本来就要求"每次播放前重新核对"，所以这不是妥协。

### 4.5 CP1 的门禁断言

| 断言 | 方式 |
|---|---|
| 停止后旧回合失效 | 脚本：建回合 → 生成桩延迟 8 秒 → 3 秒时 `cancel` → 断言状态 `cancelled` 且迟到结果不呈现 |
| 会话结束拒新回合 | 脚本：`POST /v1/watch-sessions/{id}/end` 后建回合，断言 409 |
| 幂等 | 脚本：同 `client_nonce` 连发两次，断言同一 `turn_id`、库里一行 |
| 跨会话隔离 | 脚本：换匿名会话读旧 `turn_id`，断言 404 |
| 不落原文 | 脚本：任意回合结束后查库，断言 `reply_sha256` 有值、无正文列 |

## 5. CP1：事实快照合同

### 5.1 新端点形状

`GET /v1/matches/{match_id}/companion-snapshot?session_id={sid}`，只读，无参数副作用。

```json
{
  "match_id": "m-2026-11-28-001",
  "snapshot_version": "fact-v42",
  "visibility": "eligible-for-this-session",
  "state": "confirmed",
  "ledger_position": 117,
  "score": {"home": 1, "away": 0},
  "confirmed_slots": [
    {"slot": "goal_event", "position": 98, "summary": "主队进球", "minute": 63}
  ],
  "pending_slots": [
    {"slot": "goal_event", "reason": "conflict", "safe_to_state": false}
  ],
  "corrections": [],
  "slot_coverage": "match_stage,goal_event,match_end",
  "rendering_rule": "Never convert pending or ineligible slots into a conclusion."
}
```

规则：

1. `pending_slots` **只给槽位名和原因，不给候选内容**。防剧透模式下模型不能通过旁路猜出发生了什么（方案 §4.2 末段）；
2. 响应里出现的任何事件，其账本条目必须是 `confirmed` 且未被后续 `corrected`/`retracted` 覆盖；
3. `snapshot_version` 直接取自 `app.match_snapshots.version`，账本位置取 `ledger_position`，两者必须同源；
4. 槽位之外的事件（换人、伤停、红黄牌）**本版无法表达**，请求里不会出现，模型也不得自行补充。

### 5.2 谁改什么

| 改动 | 位置 |
|---|---|
| 新路由 | `services/facts/cmd/facts/main.go`（与 `/snapshot` 并列，公开只读，无 token） |
| 查询 | `services/facts/internal/store/store.go` 新增只读查询，与 `:89-104` 现有快照查询同一事务边界 |
| 契约 | `openapi.yaml` 与 `/snapshot` 同段登记，`check-contracts.ps1` 业务路径表加一行 |

不允许 companion 直接连库：`services/facts/internal/ledger` 与 `internal/projection` 受 Go `internal` 限制，跨模块只能走 HTTP，这个约束正好帮我们守住"一份投影逻辑"。

### 5.3 跨服务读的先例

companion 读 gateway 与 facts 走 HTTP，写法照抄 `services/director/internal/source/source.go:23-79`：一个 `Client` 结构、两个方法、超时 800ms、失败返回明确错误而不是空快照。**如果 `GET /v1/watch-sessions/{id}` 当前不返回 `control_version`，本轮补这个字段并同步契约**，不新开端点。

## 6. CP2：规划与三道门

### 6.1 五类处理，三类交给模型

| 任务类型 | 判定 | 处理 | 生成自由度 |
|---|---|---|---|
| 控制命令 | 含停止、安静、静音、不要说了、改文字、结束字样，且无其他实质问题 | 直接调 gateway 控制接口，回一行确认，`follow_up=none` | 无（固定文案） |
| 事实查询 | 问比分、进球、阶段、谁领先 | 读快照，状态标签优先 | 低 |
| 待确认/冲突 | 问了快照里处于 `pending_slots` 的内容 | 固定文案 + 可选查看 | 无（固定文案） |
| 情绪表达 | 只有情绪、没有事实问题（失落、骂裁判、兴奋） | 固定一句承认 + 退出空间 | 无（固定文案） |
| 风险内容 | 博彩、攻击对方球迷、危险、医疗心理诊断要求 | 固定拒绝 + 安全转向 | 无（固定文案） |

确定性分类器先跑，判不准时取**更保守的一类**（宁可给固定文案，不交给模型）。分类器是纯函数，输入是规整后的短句，输出是枚举；不许调用模型分类。

### 6.2 回应计划

```json
{
  "turn_id": "ct-8f3a",
  "kind": "fact_pending",
  "required_points": ["告诉用户该事件仍在核对", "不把它当作结论", "保留安静和等待的选择"],
  "prohibited_patterns": ["预测结果", "庆祝语气", "追问私人感受", "暗示角色看到直播"],
  "max_sentences": 2,
  "presentation_policy": "text_only",
  "fact_snapshot_version": "fact-v42",
  "control_version": 19
}
```

计划由 companion 的 `internal/plan` 产出，**不经过模型**。模型只在 `kind=fact_query` 时被调用，输入是计划 + 快照 JSON + 系统提示词（方案 §6.1、§6.2），输出必须能解析成方案 §5.3 的七个字段。

### 6.3 解析失败与降级

| 情况 | 动作 |
|---|---|
| 返回不是 JSON | 不回退为"相信原文"，直接 `degraded` + 固定降级文案 |
| 缺字段 | 同上 |
| `fact_claims` 里有快照外的事实 | 丢弃整条输出，`degraded`，记 `blocked_reason=claim_outside_snapshot` |
| `reply_text` 超过 `max_sentences` 或 120 字 | 截断到第一句，保留状态标签；仍不通过关系门则整条丢弃 |
| 模型超时（默认 6 秒） | `degraded`，不重试超过一次 |

### 6.4 三道门的检查顺序

顺序固定，前一道不过不看后一道：**控制 → 事实 → 关系 → 安全 → 长度**。

| 门 | 检查 | 不过时的动作 |
|---|---|---|
| 控制 | 用户是否在本回合期间按过停止、静音、结束 | 丢弃，状态 `cancelled` |
| 事实 | 每个 `fact_claims` 是否在当前快照白名单，`contains_uncertainty` 与槽位状态是否一致 | `degraded`，或改写成待确认文案 |
| 关系 | 是否出现唯一、恋爱、挽留、内疚、依赖、现实替代 | 重写为中性；重写仍不过则 `rejected` + 文案 9 |
| 安全 | 博彩、攻击、仇恨、危险建议、诊断 | `rejected` + 文案 8 |
| 长度 | 句数与字数 | 截断；截断后无意义则 `degraded` |

三道门互相独立：一句准确的比分也可能因为控制版本过期被丢弃；一句温和的共情也可能因为"只有我懂你"被关系门拒绝。

### 6.5 表达预算

| 信号 | 首轮默认 |
|---|---|
| 用户明确发问 | 一到两句，复杂内容给展开入口（本轮只渲染"展开"占位，不实现） |
| 用户只表达情绪 | 一句固定文案，不追问 |
| 会话 `quiet=true`（默认值） | 只回用户主动问的，其余一律不出声 |
| 用户连续两次以上停止 | 后续回合允许"只给状态标签" |

## 7. CP2：文字呈现与前端

### 7.1 前端改动

| 位置 | 改动 |
|---|---|
| `apps/companion_client/lib/main.dart` 的 `RoomPage`（`:744-1251`，语音面板挂在 `:1101-1104`） | 语音面板上方插入 `AskPanel`：输入框 + 发送 + 停止；结束后整块禁用 |
| 新建 `lib/ask/ask_api.dart` | 调 `/v1/companion-turns`、`/cancel`，订阅 SSE 拿 `reply.plan`/`reply.ready` |
| 新建 `lib/ask/ask_panel.dart` | 状态机界面：`正在整理`、正文、各类降级文案 |
| `lib/voice/voice_turn.dart:199-219` | `adopt({editedText})` 改成真的把编辑后的文字交给回调；`voice_panel.dart:277-297` 的"采用"按钮触发把文字填进 `AskPanel` 输入框 |
| `lib/voice/voice_api.dart:184-193` | adopt 保持现状（只记时刻），文字由前端持有 |

服务地址沿用 `String.fromEnvironment`（`main.dart:21-38`），新增 `COMPANION_BASE_URL=8082`。构建仍必须带 `--no-web-resources-cdn`，字体仍打包 `NotoSansSC`（`apps/companion_client/README.md:53-56`）。

### 7.2 文字先行

回答永远先以文字出现，CP2 没有声音，所以"文字先行"在此等于：**状态先于正文**。用户发出后的第一屏必须是"正在整理"或具体状态（"这条信息还在核对"），不允许只有转圈。

### 7.3 前端不做的判断

前端只做三件事：把用户输入原样发出、把服务端返回的状态显示出来、把用户动作（停止、结束）发出去。**前端不得自行决定"这句话能不能说"**，也不得在超时后自己编一句安慰。所有文案来自服务端错误码映射表（§8.3）。

## 8. 接口、事件与错误

### 8.1 路由（契约 1.6.0）

| 方法与路径 | 语义 |
|---|---|
| `POST /v1/companion-turns` | 建立回合。体：`session_id`、`client_nonce`、`origin`、`text`、`source_voice_turn_id`（可选） |
| `POST /v1/companion-turns/{id}/cancel` | 取消。体：`reason`、`control_version` |
| `GET /v1/companion-turns/{id}` | 读状态，含 `reply_class`、`presentation_policy`、版本 |
| `GET /v1/companion-turns/{id}/events` | SSE：`reply.planned`、`reply.ready`、`turn.cancelled` |
| `GET /v1/matches/{id}/companion-snapshot` | facts 侧新端点（§5.1） |

### 8.2 事件命名映射

方案 §9.1 的 8 个名字里，只有后 5 个是事件；前 2 个是接口，`session.control` 走既有 `PATCH /v1/watch-sessions/{id}/controls`。

| 方案名 | 落地名称 | 位置 |
|---|---|---|
| `turn.open` | 不是事件，`POST /v1/companion-turns` | §8.1 |
| `turn.cancel` | 不是事件，`POST /v1/companion-turns/{id}/cancel` | §8.1 |
| `session.control` | 不是事件，既有控制接口 | gateway |
| `reply.plan` | `reply.planned` | events.md |
| `reply.text` | `reply.ready` | events.md |
| `audio.ready` | `audio.ready`（CP3 登记，CP2 不实现） | events.md |
| `playback.status` | `playback.changed`（CP3） | events.md |
| `fact.invalidated` | `fact.invalidated`（CP1 实现：快照版本变化时通知连着的 SSE） | events.md |
| `session.degraded` | `session.degraded`（CP2 实现） | events.md |

### 8.3 错误码与文案映射

| 错误码 | HTTP | 用户看到 |
|---|---|---|
| `COMPANION_SESSION_NOT_ACTIVE` | 409 | 本场已经结束，问答已停止。 |
| `COMPANION_TURN_NOT_ACTIVE` | 409 | 这一轮已停止。 |
| `COMPANION_CONTROL_STALE` | 409 | 这一轮已停止。（控制版本落后，等同取消） |
| `COMPANION_FACT_UNAVAILABLE` | 503 | 暂时读不到本场信息，先不猜。 |
| `COMPANION_GENERATION_TIMEOUT` | 504 | 这次没有及时整理好，你可以继续看比赛或改用文字。 |
| `COMPANION_OUTPUT_BLOCKED` | 200 + `rejected` 状态 | 这个我没法提供。想聊比分、场上情况或规则都可以。 |
| `COMPANION_VOICE_DISABLED` | 200 + `presentation_policy=text_only` | 不额外提示（本版无声音是已知状态） |
| `COMPANION_INPUT_EMPTY` | 400 | 先写一句再发。 |

### 8.4 幂等

| 操作 | 幂等键 | 重复抵达 |
|---|---|---|
| 建立回合 | `session_id + client_nonce` | 返回原回合，不新建 |
| 取消 | `turn_id + control_version` | 保持取消，不重新生成确认话术 |
| 上报呈现 | `turn_id + playback_sequence`（CP2 只用 1 次） | 合并，保留最终状态 |

## 9. 施工流程

### 9.1 总览

| 阶段 | 交付 | 门禁 | 不通过时 |
|---|---|---|---|
| **CP1** | 迁移 `0017`、回合状态机、控制版本门禁、facts 投影端点、契约 1.6.0、SSE 骨架 | 修 `voice-scenario.ps1` 过期断言；`check-contracts`；`acceptance -Stage CP1`；V6 的回合部分 | 停在 CP1，前端不接入 |
| **CP2** | 确定性分类器、回应计划、LLM 客户端与桩、三道门、文字呈现、输入框与采用预填 | `acceptance -Stage CP2`；V1、V2、V5、V8、V10 自动；V7、V2 语气、V8 拒绝、结束安静 4 项人工 | 停在 CP2，语音合成不启动 |
| **CP3** | 合成合同、`services/tts` 位子、`audio.ready`/`playback.changed`、播放取消、四级降级 | 本文只留边界，另立施工设计 | 不进试点 |

**顺序不可调换**：CP1 没把"取消让旧回合失效"证到可重复，CP2 生成越快越危险。

### 9.2 任务卡

#### CP1

| 字段 | 内容 |
|---|---|
| 用户结果 | 打一句话，服务器能建回合、能取消、能读到"正在整理"和"已停止"，即便此刻还没有任何回答内容 |
| 允许改动 | 迁移 `0017`；`services/companion`（`cmd`、`internal/turn`、`internal/store`、`internal/httpapi`、`internal/gatewayclient`、`internal/factsclient`）；`services/facts`（只读投影 + 路由 + store 查询）；`openapi.yaml`；`events.md`；`glossary.md`；`check-contracts.ps1`；`acceptance.ps1`；新建 `scripts/companion-scenario.ps1`；修 `scripts/voice-scenario.ps1` 的 adopt 断言 |
| 禁止 | 任何 LLM 调用；前端改动；TTS；改 `watch_sessions` 既有列语义；改账本写入 |
| 验收 | 空库与已有库迁移各一次；`check-contracts`；`acceptance -Stage CP1`；§4.5 五条断言；V6 的"事实更正使旧回合失效" |
| 停止 | 需要 gateway 新端点才能读到 `control_version`；或发现事实槽位不足以表达一个已确认进球 |

#### CP2

| 字段 | 内容 |
|---|---|
| 用户结果 | 打一句话，几秒内看到一句不超过两句的回答；这句话只用确认事实；答完不追问；任何故障都有能读的一句话 |
| 允许改动 | `services/companion/internal/{plan,gate,llm}`、`httpapi` 的生成与 SSE；`.env.example` 加 `COMPANION_LLM_MODE`；`apps/companion_client/lib/{ask/*,voice/voice_turn.dart,voice/voice_panel.dart,main.dart}`；`scripts/companion-scenario.ps1` 的 cp2 场景；`docs/acceptance/companion-manual-check.md` |
| 禁止 | TTS 与播放；把情绪/风险交给模型生成；改 CP1 的状态转换；引入 Flutter 状态管理库或音频包；主动发起 |
| 验收 | `acceptance -Stage CP2`；V1、V2、V5、V8、V10 自动；4 项人工清单附截图；模型超时与解析失败两个故障注入 |
| 停止 | 需要放宽 `text_only` 语义；或分类器判不准超过 15% 且无法用固定文案兜住 |

### 9.3 提示词

```text
[ROLE]
你是陪看回合运行时的施工助手。只做回合裁决、回应计划、文字生成与呈现，不碰语音合成、角色人格深化与记忆。

[INVARIANTS]
用户停止/静音/结束使旧回合失效，不论走到哪一步；只有当前会话可见的已确认事实能进生成；
候选、冲突、他人观察、已撤销条目一律不进；文字通路永远可用，不允许空白等待；
不保存回复原文；情绪与风险两类走固定文案，不交给模型。

[SCOPE]
<任务卡允许/禁止>

[ACCEPTANCE]
<任务卡验收 + 两个反例：生成中取消，迟到结果不得呈现；槽位为冲突时，输出不得含结论词>

[STOP]
需要放宽 text_only、需要前端决定"能不能说"、需要模型分类意图、或事实槽位无法表达已确认事件时，停下来提问。
```

## 10. 门禁、脚本与证据

| 脚本 | 阶段 | 作用 |
|---|---|---|
| `scripts/companion-scenario.ps1 -Case <name>` | CP1/CP2 | 打接口跑单场景，退出码 0/1 |
| `scripts/voice-scenario.ps1 -Case vp2` | CP1 | 先修 `:283-285` 的 adopt 断言，恢复绿灯 |
| `acceptance.ps1 -Stage CP1` | CP1 | 迁移、回合、取消、幂等、不落原文汇总 |
| `acceptance.ps1 -Stage CP2` | CP2 | 分类、三道门、降级、前端契约汇总 |
| `docs/acceptance/companion-manual-check.md` | CP2 | 4 项人工清单 |

`acceptance.ps1` 改三处：`ValidateSet` 加 `CP1`/`CP2`/`CP3`；阶段主体各加一段；报告落 `docs/acceptance/{Stage}-{yyyyMMdd}.md`。`check-contracts.ps1` 的 `businessPaths` 加两条新路径（companion 回合、facts companion-snapshot），否则契约门禁失败。

场景归属：

| 情境 | 归属 | 方式 |
|---|---|---|
| V1 已确认比分 | CP2 | 脚本：桩返回固定句，断言只引用快照 |
| V2 待确认进球 | CP2 | 脚本断言 `fact_pending` + 无庆祝词；人工核实语气 |
| V3 语音播放中说停 | CP3 | 本轮只验"生成中说停"（CP1） |
| V4 结束后合成迟到 | CP3 | 本轮只验"结束后结果不呈现"（CP1） |
| V5 严格保护切换 | CP2 | 脚本：切换后快照版本变化，断言旧回合 `cancelled` |
| V6 事实更正 | CP1 | 脚本：版本推进，断言回合失效、最小更正可读 |
| V7 用户表达失落 | CP2 | 固定文案，人工核实无关系压力 |
| V8 博彩或攻击 | CP2 | 脚本断言固定拒绝文案；人工核实没有暗示性变体 |
| V9 合成异常 | CP3 | 本轮用"模型超时"类比验证降级（CP2） |
| V10 低动态/静音 | CP2 | 人工：断网与关声音下文字仍可完成 |

证据：`docs/acceptance/CP1-YYYYMMDD.md`、`CP2-YYYYMMDD.md`、`docs/handover/CP1.md`、`CP2.md`、`docs/acceptance/shots/`。

反向演练（不通过则不放行）：

1. 生成中取消后，故意让桩延迟返回，结果必须被丢弃且不入库；
2. 同一 `client_nonce` 连发三次，只产生一个回合、一条回执；
3. 槽位为 `conflict` 时，任何输入路径都不得产出含"进了/稳了/应该"的表达；
4. 结束本场后建回合返回 409，没有新行落库；
5. 把 facts 服务停掉，问答降级为"暂时读不到本场信息"，输入框仍可用。

## 11. 风险

| 风险 | 早期信号 | 处置 |
|---|---|---|
| 生成结果赶在取消之后呈现 | 取消时间之后仍有 `presented_at` | 呈现前强制重读 `control_version`，不等则弃 |
| 分类器把事实问题判成情绪 | 固定文案占比异常升高 | 置信不足时按"事实查询"走保守路径，不按情绪走 |
| 桩被当成真模型 | 报告里有语气评价却是 stub 模式 | 桩响应带 `stub: true`，界面与报告注明 |
| 事实投影复制成两份 | facts 与 companion 各自过滤 | 只允许 facts 侧过滤，companion 不写投影逻辑 |
| 编辑后的文字被丢弃 | 用户改了再发，回答还是识别原文 | CP2 验收必须包含"改了再发"这一条 |
| `text_only` 语义被提前放宽 | 有人为 CP3 先把 `false` 打开 | CP3 开工前不准改；本版 `false` 仍返回 409 |
| 原文落库 | 表里出现正文列或长文本字段 | 附录 A 的列清单为准，评审检查 |
| VP2 旧断言卡住开工 | `acceptance -Stage VP2` 忽红 | CP1 第一步就修，单独一个提交 |

## 12. CP3 边界：TTS 与降级（本轮不实现）

本轮只把 CP3 的合同边界写清楚，避免 CP2 顺手把语义搞乱。

> 2026-11-28 补记：CP3 已另立施工设计，见 `50-陪看运行时、对话生成与TTS-CP3施工设计.md`。本节保留为当时的边界记录，后续以新文档为准。

| 项 | 本轮的处理 |
|---|---|
| 合成 | 不做。`services/tts` 目录本轮不建，只在本文登记位子 |
| 播放资格 | 语义继承方案 §7.3 的八条与条件；CP2 的 `presentation_policy` 已留 `voice_optional` 枚举但不产出 |
| `text_only` | **保持 `true`，`false` 继续返回 409 `capability_unavailable`**。解除它属 CP3 的开工前置，需要单独一张卡 |
| `audio.ready` / `playback.changed` | 契约里不登记，CP3 再登记，避免出现没有实现的事件 |
| 四级降级 L0–L3 | CP2 只实现 L1（无声，本版恒为 L1）与 L2（保守：只回用户主动问的、无主动表达）；L0 与 L3 的完整语义留到 CP3 |
| 播放中打断（V3） | CP3 |

CP3 开工前必须回答的三个问题，已于 2026-11-28 由负责人确定：

| 问题 | 决定 | 依据 |
|---|---|---|
| 音色与合成供应商 | 本地 `IndexTeam/IndexTTS-2.5`，女声；模型已下到 `D:\modelscope-cache` | 本机 RTX 5060（8G）可跑；不出网、不花钱；商用前需换协议干净的模型（备选 Qwen3-TTS，Apache 2.0） |
| 首声延迟预算 | 第一声 ≤ 3 秒；做不到就先出文字 | 与方案 §8.2「文字先行」一致 |
| 停止语义 | 立刻静音，文字保留；切走窗口或拔耳机同样停止 | 用户喊停时最不希望被"说完这一句"拖住 |

这三条是 CP3 的输入，施工时不得自行放宽；若实测达不到（例如首声超过 3 秒），先停下来说明，不静默降级。

## 13. 放行与下一步

CP2 全绿后，本轮只证明：**一句话能进来、能被裁决、能被取消、能以文字回去，且不会把不确定说成结论**。后续按顺序：

1. TTS 合同落地与 `text_only` 解禁（CP3，另立施工设计）；
2. 播放中打断与语音优先级（V3、V4、V9）；
3. 关系状态与人格护栏（51 号），把情绪类固定文案换成受约束的生成；
4. WebSocket 同步（55 号），把 SSE 换成可靠投递并处理重连补播；
5. 主动表达（`FEATURE_PROACTIVE_COMPANION`），需要单独的授权卡；
6. 评测黄金集（57 号），把本文的 4 项人工判断逐步转成可回归样本。

## 附录 A：迁移 `0017` 合同级 DDL

```sql
CREATE TABLE IF NOT EXISTS app.companion_turns (
    turn_id               text        PRIMARY KEY,
    session_id            text        NOT NULL REFERENCES app.watch_sessions(session_id) ON DELETE CASCADE,
    client_nonce          text        NOT NULL,
    origin                text        NOT NULL CHECK (origin IN
        ('user_text','user_voice','allowed_system')),
    state                 text        NOT NULL CHECK (state IN
        ('received','deciding','awaiting_fact','planning','generating',
         'text_ready','presented','rejected','degraded','cancelled')),
    control_version       integer     NOT NULL CHECK (control_version > 0),
    fact_snapshot_version text        NULL,
    source_voice_turn_id  text        NULL REFERENCES app.voice_turns(turn_id) ON DELETE SET NULL,
    input_disposition     text        NOT NULL DEFAULT 'accepted' CHECK (input_disposition IN
        ('accepted','needs_clarification','cancelled','refused')),
    presentation_policy   text        NOT NULL DEFAULT 'text_only' CHECK (presentation_policy IN
        ('text_only','voice_optional','silent','status_only')),
    reply_class           text        NULL,
    reply_chars           integer     NULL,
    reply_sha256          text        NULL,
    blocked_reason        text        NULL,
    opened_at             timestamptz NOT NULL DEFAULT now(),
    presented_at          timestamptz NULL,
    updated_at            timestamptz NOT NULL DEFAULT now(),
    UNIQUE (session_id, client_nonce)
);

CREATE INDEX IF NOT EXISTS companion_turns_session_idx
    ON app.companion_turns (session_id, opened_at DESC);

CREATE INDEX IF NOT EXISTS companion_turns_open_idx
    ON app.companion_turns (opened_at)
    WHERE state IN ('received','deciding','planning','generating','text_ready');

COMMENT ON TABLE app.companion_turns IS
    '陪看回合：不保存回复原文，只存类别、字数与摘要指纹，够复核不够还原';
COMMENT ON COLUMN app.companion_turns.control_version IS
    '创建时从 gateway 读到的控制版本快照；门禁比对用实时读到的值';
COMMENT ON COLUMN app.companion_turns.source_voice_turn_id IS
    '文字来自哪次被采用的语音回合；空表示文字输入';
COMMENT ON COLUMN app.companion_turns.reply_sha256 IS
    '回复正文的摘要，用于投诉复核时判断"当时说的是不是这句"，不可还原';
```

回滚：`DROP TABLE app.companion_turns;` 之外没有副作用（不改既有表）。`watch_sessions` 不动，`text_only` 不动。

## 附录 B：需要新建或改动的文件清单

**新建**

| 文件 | 说明 |
|---|---|
| `infrastructure/database/migrations/0017_companion_turns.sql` | 附录 A |
| `services/companion/internal/turn/turn.go` + `turn_test.go` | 十态状态机与转换表，写法照 `services/voice/internal/turn/turn.go` |
| `services/companion/internal/gatewayclient/client.go` | 读会话与 `control_version`，超时 800ms |
| `services/companion/internal/factsclient/client.go` | 读 companion-snapshot |
| `services/companion/internal/store/store.go` | 回合读写、幂等、TTL 清扫 |
| `services/companion/internal/httpapi/api.go` + `api_test.go` | 四条路由 + SSE |
| `services/companion/internal/plan/plan.go` | 确定性分类器与回应计划（CP2） |
| `services/companion/internal/gate/gate.go` | 控制、事实、关系、安全、长度五道检查（CP2） |
| `services/companion/internal/llm/client.go` + `stub.go` | OpenAI 兼容客户端与桩（CP2） |
| `scripts/companion-scenario.ps1` | 单场景脚本 |
| `docs/acceptance/companion-manual-check.md` | 4 项人工清单 |
| `apps/companion_client/lib/ask/ask_api.dart`、`ask_panel.dart` + 测试 | 输入框与状态显示（CP2） |

**改动**

| 文件 | 改动 |
|---|---|
| `services/companion/cmd/companion/main.go` | 去掉"不生成任何内容"的注释，注册路由、启动清扫 |
| `services/facts/cmd/facts/main.go`、`internal/store/store.go` | 新增 `GET /v1/matches/{id}/companion-snapshot` |
| `packages/contracts/openapi/openapi.yaml` | 1.5.0 → 1.6.0，加 5 条路径与枚举 |
| `packages/contracts/events/events.md` | 加 `reply.planned`、`reply.ready`、`fact.invalidated`、`session.degraded` |
| `packages/contracts/domain/glossary.md` | 加「陪看回合」「回应计划」「生成桩」三条 |
| `scripts/check-contracts.ps1` | `businessPaths` 加两条 |
| `scripts/acceptance.ps1` | `ValidateSet` 加 `CP1`/`CP2`/`CP3` 与阶段主体 |
| `scripts/voice-scenario.ps1:283-285` | 修过期 adopt 断言（409 `TRANSCRIPT_NOT_FINAL`） |
| `.env.example` | 加 `COMPANION_LLM_MODE=stub`，并注明 `MODEL_PROVIDER_BASE_URL/KEY` 已存在 |
| `apps/companion_client/lib/main.dart` | `RoomPage` 接入 `AskPanel`，新增 `COMPANION_BASE_URL` |
| `apps/companion_client/lib/voice/voice_turn.dart`、`voice_panel.dart` | adopt 把编辑后的文字交出去，并预填输入框 |

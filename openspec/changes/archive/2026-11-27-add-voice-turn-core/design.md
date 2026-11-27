# Design

## Context

动机见 `proposal.md`，需求见 `specs/voice-turn/spec.md`。影响设计的现状：

- 代码仓已存在 6 个 Go 服务（gateway 8080、facts 8081、companion 8082、realtime 8083、privacy 8084、director 8085），客户端是 Flutter web，直接连 gateway/facts/privacy。
- `services/realtime` 的 `internal` 只有 `.gitkeep`，它的职责留给 55 号的 WebSocket 同步。
- 客户端 `main.dart` 目前明确声明"不请求麦克风"，没有任何录音依赖。
- 迁移到 `0012`；`app.watch_sessions` 已有 `session_id` 与 `state` 字段，可做外键与活动性判断。
- 契约 1.3.0 已登记 `voice.interrupted` 与 `feature_voice_transcript_retention`，但没有语音路径。
- 详尽施工步骤与参数初值在 `docs/5.AI Coding工程实践/49-语音输入、VAD与ASR链路-施工设计.md`，本文件只记录架构级决定。

## Goals / Non-Goals

**Goals:**

- 用最小表面积证明"用户主动开始才有声音外发""取消能立即掐断"这两条，且证据可脚本复现。
- 让真识别接入时不需要改动调用方：桩与真实现共享同一接口边界。
- 累计一次可归档的规格记录，把语音从"桌面文档里的约定"变成"spec 库里的约束"。

**Non-Goals:**

- 不做流式临时文本与 `/adopt`；不接任何识别供应商；不做 TTS、WebSocket 传音频、多端录音。

## Decisions

### 1. 独立服务 `services/voice`，端口 8086

新建模块而不是并入 `realtime` 或 `gateway`。`realtime` 是给 55 号的连接管理留的，音频混进去以后难以按职责拆分；`gateway` 负责会话与用户路由，把音频字节塞进去会让它的失败域变大。客户端已有直连多个服务的惯例（facts、privacy），沿用这一惯例。

替代方案：并入 `realtime`（推迟且耦合）、并入 `gateway`（拒绝）。

### 2. 传输用 HTTP 分段，不用 WebSocket

20–60 毫秒一帧、最长 30 秒的短回合，HTTP 分段足以承载，且不需要先完成 55 号的连接管理与重连语义。代价是每帧一次请求开销；在 20 毫秒帧长下用元数据帧与批量上传都可缓解，本轮先按最简单实现。

替代方案：WS 边录边传（延迟更好，但把两个未完成能力绑在一起）。

### 3. 采集与 VAD 放在浏览器，服务端只收"确认过的分段"

`specs/voice-turn` 要求预热帧不上传、未确认语音不发送。若把 VAD 放服务端，这两条承诺在语义上就不成立。因此浏览器侧承担 `getUserMedia`、重采样到 16 kHz、帧切分与 VAD 判定，服务端只做顺序与格式校验。

替代方案：服务端 VAD（实现简单，但与规格冲突，已排除）。

### 4. 识别桩与真识别共享同一接口边界

`asr.Recognizer` 是唯一入口，桩由环境变量 `VOICE_ASR_MODE` 决定行为（`final_fixed` / `uncertain` / `off`）。开关放在服务端配置而非请求参数，否则客户端可以自己要求"成功"，验收失去意义；响应统一带 `stub: true`，避免桩被当成真识别结果。

替代方案：请求参数指定模式（拒绝）、直接接一家供应商（选型未定，会把成本决策塞进本轮）。

### 5. 数据模型：两张表，不存音频与文本

`app.voice_turns` 存回合状态与操作去重键，`app.voice_segments` 只存技术摘要（序号、偏移、时长、格式版本）。转写文本只在响应里出现，不落库。理由是规格要求"不持久化原始音频与转写文本"，而幂等、取消与验收报告又需要状态留存。

替代方案：音频落盘便于调试（拒绝）；状态只放内存（重启丢状态，幂等与迟到帧判断都会失效）。

### 6. 取消优先级写进 SQL 守卫

`Complete` 用 `WHERE state = 'sealing'` 更新识别结果，用户在此期间取消则更新零行，按取消返回；`AddSegment` 与 `Seal` 在持锁读回合后，再读一次 `app.watch_sessions.state`，本场已结束就把回合作废并清理。把优先级放在数据库条件里，而不是应用层判断，避免并发下"先查后改"的窗口。

### 7. 会话引用字段统一 `session_id`

路径仍是 `/v1/watch-sessions/{id}`，新契约字段一律 `session_id`，与词汇表英文键 `session` 对齐，并在词条里写明两者是同一个东西。

### 8. 验收复用 `acceptance.ps1`，浏览器项单独人工清单

VP1/VP2 走同一入口，场景脚本用 `-Case vp1|vp2` 限定范围；浏览器侧（V6、V10、V11）不在脚本能力范围内，改为 `docs/acceptance/voice-manual-check.md` 人工清单加截图。宁可把"脚本绿灯只覆盖服务端"写清楚，也不假装全绿。

## Risks / Trade-offs

- VAD 参数是想当然的初值 → 用 `vad_profile` 版本化，真机记录噪声与语言条件后再调；调参必须留证据。
- Flutter web 取原始音频比特不容易 → 用 `web/index.html` 内嵌 JS 互操作，先小步验证能否拿到 16 kHz 单声道帧；拿不到就停在 VP2，不上线语音入口。
- 桩被当成真识别 → 响应 `stub: true`、界面文案标注、验收情境包含"客户端要求成功"。
- 人工项被跳过 → 报告缺 `docs/acceptance/shots/` 即视为未验收。
- 迁移与手写 SQL 漂移 → 空库与已有库各跑一次；场景脚本自带临时会话并在结束时清理。

## Migration Plan

1. 应用 `0013_voice_turns.sql`（幂等，可重复执行）；空库与已有库各验证一次。
2. 启动 `services/voice` 与其余服务并列，不影响现有路径；`VP1`/`VP2` 门禁通过后才接客户端入口。
3. 回滚：停服务即可，客户端不显示入口；表可保留（含 `ON DELETE CASCADE`，随会话删除而清）。确认无引用后再 `DROP` 两张表。

## Open Questions

- 真识别供应商选型（语言、成本、是否本地）；不影响本轮规格与任务拆分。
- 浏览器重采样精度是否需要更高阶算法；先记录设备原始采样率，用真机数据再决定。
- 回合元数据保留 24 小时是否够用；等第一次排障后再定。

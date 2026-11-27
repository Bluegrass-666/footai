# 语音输入、VAD 与 ASR 链路：施工设计

> 文档性质：施工设计。对应方案 `49-语音输入、VAD与ASR链路.md`，只规定"怎么干"，不重写"做成什么样"。方案里的边界、状态机、验收情境编号（V1–V14）全部继承，本文只补它们落地的文件、命令、门禁与停止条件。
>
> 本轮范围：只做前半段。点开麦、录音、判断有没有人说话、随时能停、封口后拿到一段文字。识别服务用桩（固定返回），不接真供应商。
>
> 形成时间：2026-11-27。
> 代码仓：`D:\workspace\football-companion`（git，remote `github.com/Bluegrass-666/footai`，main，起点 `bc7c50d`）。
> 规划与本文：`C:\Users\PC\Desktop\黑小松`（非 git）。

## 0. 一页摘要

**本轮要交付的用户结果**：在浏览器里看比赛时，用户点"开始说话"，界面马上说"正在听"，说几句，点停止，两秒内看到一段可以编辑的文字；全程随时能取消，取消后服务器不再接收任何这一轮的声音。

**起点**：语音代码为零。客户端是 Flutter web，明确写着"不请求麦克风"，没有任何录音依赖。迁移到 `0012`，验收脚本的阶段白名单停在 `E1`。

**三个不变量**（整个施工期间不许破）：

1. 没有用户点"开始"，就没有一个字节的声音离开浏览器；
2. 停止、静音、结束、取消的优先级高于识别和一切后续动作；
3. 临时文字不能驱动任何动作，只有用户采用后的文字才进入下一步。

**交付物**：新服务 `services/voice`（8086）、浏览器录音与 VAD、识别桩、迁移 `0013`、两个验收阶段 `VP1`/`VP2`。

## 1. 目标、范围与完成定义

### 1.1 本阶段真实结果

| 用户看到 | 前提 |
|---|---|
| 页面上有一个"开始说话"的入口，旁边写着"只在你说完这一段前接收声音" | 不打开麦克风也能看到全部页面 |
| 点下去，浏览器弹麦克风许可；拒绝后文字路径完全不受影响 | 拒绝不重弹 |
| 许可给了以后，界面说"正在听，可随时停止" | 此刻才开始有声音离开浏览器 |
| 说话时能看到电平或"正在接收"的迹象，但看不到乱跳的临时文字 | 本阶段不做真识别，临时文字只来自桩 |
| 点停止，界面说"已停止接收，正在整理文字"，随后出现一段可编辑文字 | 桩返回两种情况之一 |
| 任何时候点取消，界面立刻回到文字待命，服务器拒绝后续帧 | 迟到帧被丢弃，不报错也不复活 |

### 1.2 非范围

本轮不做：真识别供应商、临时文本的流式更新显示、编辑后发送、`/adopt` 之后的意图理解、语音输出（TTS，属 50 号）、WebSocket 传音频（属 55 号）、多语言与球员词表纠错、跨设备与跨会话恢复、任何原始音频的落盘或长期保留、声纹与环境声分析。

### 1.3 完成定义

同时满足才算完成：

1. 未点开始的页面，网络面板里没有任何发往 `/v1/voice-*` 的请求；
2. 拒绝许可后，提问、控制、结束本场三条路径与现在完全一致；
3. 停止后 1 秒内不再有新帧发出，服务器对该回合后续帧返回 `VOICE_TURN_NOT_ACTIVE`；
4. 取消后 5 秒内到达的迟到帧被丢弃，回合状态读到 `cancelled`；
5. 桩返回 `uncertain` 时，界面给的是"可以重说或改用文字"，不自动发送；
6. 同一个 `operation_id` 重复调用只产生一次结果；
7. 换一个匿名会话，看不到上一个会话的回合、文本或状态；
8. `acceptance.ps1 -Stage VP1` 与 `-Stage VP2` 都产出报告并全绿。

## 2. 决策与基线

### 2.1 已确认决策

| 决策 | 结论 | 理由 |
|---|---|---|
| 交付形态 | 新建 `49-…-施工设计.md`，不并入方案或对话执行版 | 44–48 都是这个配对；对话执行版讲怎么跟 AI 对话，本文讲改哪些文件 |
| 本轮范围 | 只做 P1+P2，识别用桩 | 采集层能独立证明"用户控制优先"，供应商选型是另一件事 |
| 执行者 | AI 写代码，人做决定与验收 | 与 D1–E1 的既有节奏一致 |
| 服务位置 | 新建 `services/voice`，端口 8086 | 方案 6.5 已按此命名；`realtime` 留给 WebSocket（55 号） |
| 传输 | HTTP 分段上传，第一版 PCM 不压缩 | 方案 6.1 的接口形状；不依赖 WS 基础设施 |
| 录音与 VAD 位置 | 都在浏览器里 | 保证"预热帧不上传""没确认语音就不发"两条承诺成立 |
| 浏览器实现 | `web/index.html` 内嵌一小段 JS + Dart 侧包装 | Flutter 里直接解析音频要走 AudioWorklet，JS 侧更短更稳 |
| 阶段命名 | `VP1`、`VP2` | 避开与情境编号 V1–V14 同名 |
| 桩行为 | 两种模式：固定最终文本、固定不确定 | 否则 V7「低可信不自动发送」无从验证 |
| 桩开关 | 环境变量 `VOICE_ASR_MODE` | 放进请求参数等于让客户端自己要求成功 |
| 会话校验 | 语音服务只读 `app.watch_sessions` | 每帧问网关太慢；不校验等于任何编号都能传声音 |
| 浏览器部分验收 | 人工清单 + 截图，服务器部分脚本自动化 | 仓库没有浏览器驱动家底，第一版不值得先搭工具链 |
| 会话引用字段 | `session_id` | 与词汇表英文键 `session` 一致；路径仍是 `/v1/watch-sessions/{id}` |

### 2.2 起点差距

| 项 | 现状 | 本轮要变成 |
|---|---|---|
| 语音代码 | 零。`services/realtime`、`services/companion` 的 `internal` 只有 `.gitkeep` | `services/voice` 可跑、可测 |
| 客户端录音 | 无任何录音依赖；`main.dart` 写着"不请求麦克风" | 有入口、有录音、有 VAD，且那句话改成"只在你说的一段内请求麦克风" |
| 契约 | `openapi.yaml` 只有一个隐私开关 `feature_voice_transcript_retention`；`events.md` 登记了 `voice.interrupted` | OpenAPI 1.4.0 加 7 条语音路径；events 补齐 `voice.*` |
| 迁移 | 到 `0012_eligibility.sql` | 新增 `0013_voice_turns.sql` |
| 验收 | `acceptance.ps1` 白名单到 `E1` | 加 `VP1`、`VP2`，报告走 `docs/acceptance/VP{n}-{日期}.md` |
| 构建 | `go.work` 8 个模块 | 9 个 |
| 词汇表 | 37 条，无「语音回合」「音频分段」「采集状态」 | 补 3 条 |

### 2.3 与相邻文档的边界

| 文档 | 边界 |
|---|---|
| 48 实时观察与直播延迟 | 语音转出的文字只是"用户表达"，不是赛事事实；采用后的提问仍要过资格判定 |
| 50 陪看运行时与 TTS | 声音输出完全不在本文；打断关系只留状态位，不实现播放停止 |
| 55 WebSocket 同步 | 本文音频走 HTTP；`voice.*` 事件第一版由前端轮询或直接响应对齐，不依赖 WS |
| 53 Flutter 多端 | 本文只保证 web 目标；移动端录音另立 |
| 58 安全与隐私 | 本文只实现最小保留与取消优先级；加密、审计、演练不在此 |

## 3. 术语

| 术语 | 英文键 | 含义 | 不是什么 |
|---|---|---|---|
| 语音回合 | `voice_turn` | 一次用户主动发起、可随时停止的短输入，绑定一个 `session_id`，有唯一 `turn_id` | 持续收音会话；一条消息 |
| 音频分段 | `audio_segment` | 回合内按固定时长切出的声音小块，带回合内递增序号 | 一段完整录音 |
| 采集状态 | `capture_state` | 浏览器侧"是否正在接收声音"的可枚举状态 | 识别进度 |
| 识别桩 | `asr_stub` | 代替真识别服务的固定返回实现 | 供应商适配层 |
| 本场会话 | `session` | 沿用词汇表既有条目；本文新接口里引用它的字段一律写 `session_id` | 账号；跨场人格 |

补充说明（写进词汇表时一并登记）：接口路径仍是 `/v1/watch-sessions/{id}`，字段名是 `session_id`，两者指同一个东西，不是两个概念。

## 4. 许可与状态（VP1）

### 4.1 四件事分开

| 选择 | 默认 | 落地位置 |
|---|---|---|
| 麦克风输入 | 仅在用户主动开始的一轮内有效 | 回合状态 + 浏览器轨道生命周期 |
| 声音输出 | 保持静音（本轮无 TTS） | 沿用 `watch_sessions.text_only`，不改语义 |
| 转写保留 | 不保留文本，只留技术摘要 | 服务端只存状态，不存文本 |
| 诊断同意 | 不收集原始声音 | 无音频落盘，日志只记时长与错误类别 |

注意：`0003_session_controls.sql` 里 `text_only` 的注释写的是「本版本无声音能力，固定为 true」。本轮要改这句注释，说明它只约束**输出**，语音输入不受它影响，否则后人会以为开语音要动这个字段。

### 4.2 状态机（实现态名与用户文案）

| 状态键 | 用户看到的话 | 进入条件 | 允许的动作 |
|---|---|---|---|
| `idle_text` | 文字待命 | 初始 / 任何结束态 | 开始说话、文字输入、结束 |
| `requesting` | 正在请求麦克风许可，尚未开始接收 | 用户点了开始 | 取消 |
| `preparing` | 正在准备麦克风，尚未发送内容 | 许可已给、设备可用 | 取消、改文字 |
| `capturing` | 正在听，本轮可随时停止 | 预热通过，开始发帧 | 停止、取消、静音 |
| `sealing` | 已停止接收，正在整理文字 | 用户停止或 VAD 封口 | 取消本轮、文字提问 |
| `review` | 这段文字可以编辑、发送或放弃 | 桩返回 final | 编辑、重发（本轮仅展示与编辑，发送留到下一阶段） |
| `uncertain` | 没有听清楚，可以编辑、重说或改用文字 | 桩返回 uncertain | 编辑、重说、取消 |
| `failed` | 这次没能整理成文字，文字输入仍可用 | 超时、缺帧、格式错误 | 重说、改文字 |

不合法的转换一律拒绝，不做事后补偿：`requesting → capturing`、`sealing → capturing`、`cancelled → capturing`。

### 4.3 用户文案（照抄，不要改写）

1. 入口说明："只在你说完这一段前接收声音"
2. 许可被拒："没有麦克风许可，仍可完整使用文字。"
3. 设备不可用："暂时找不到可用麦克风。"
4. 预热："正在准备麦克风，尚未发送内容。"
5. 正在接收："正在听，可随时停止。"
6. 停止后："已停止接收，正在整理文字。"
7. 待确认："这段文字可以编辑、发送或放弃。"
8. 不确定："没有听清楚，可以编辑、重说或改用文字。"
9. 环境嘈杂："环境较嘈杂，可以按住说话或改用文字。"
10. 缺帧："这段语音没有完整送达。"
11. 超时："这次没能及时整理成文字。"
12. 取消："这一轮已取消。"
13. 会话结束："本场已经结束，语音已停止。"
14. 服务不可用："语音暂时不可用，可以用文字继续。"

### 4.4 文字替代

页面上任何时候都必须存在：文字输入框、结束本场按钮。语音入口隐藏或不可用时，这两样不消失、不置灰、不换位置。

## 5. 音频合同（VP1）

### 5.1 协商字段与初值

| 字段 | 初值 | 说明 |
|---|---|---|
| `contract_version` | `1.4.0` | 与 OpenAPI 同步 |
| `format_version` | `v1` | 音频格式版本，独立于契约版本 |
| `channels` | `1` | 单声道 |
| `sample_rate_hz` | `16000` | 浏览器侧重采样后上传 |
| `encoding` | `pcm_s16le` | 第一版不压缩；`opus` 进允许清单但客户端不选 |
| `frame_ms` | `20`（范围 20–60） | 20 ms = 320 采样点 = 640 字节 |
| `max_turn_seconds` | `30` | 硬上限，到点停止接收，保留已收内容 |
| `max_silence_ms` | `1800` | 硬上限，超过即封口 |
| `expires_at` | 创建后 5 分钟 | 过期后 `start` 直接失败 |

设备采样率由浏览器决定，客户端负责从设备原生率重采样到 16 kHz。重采样算法第一版用线性插值即可，不引入第三方音频库。

### 5.2 分段信封

```json
{
  "turn_id": "vt_01J9Q...",
  "session_id": "ws_01J9Q...",
  "segment_id": "seg_0007",
  "sequence": 7,
  "audio_offset_ms": 420,
  "duration_ms": 20,
  "format_version": "v1",
  "capture_state": "speech_active",
  "sent_at": "2026-11-27T20:15:42Z"
}
```

服务端处理规则：

- 重复 `segment_id`：返回已接收，不重复入库；
- 序号跳号：返回 `SEGMENT_OUT_OF_ORDER`，标记缺口，不回填；
- 已取消回合的帧：返回 `VOICE_TURN_CANCELLED` 并丢弃；
- 单帧超过协商上限，或格式不在允许清单：`AUDIO_FORMAT_UNSUPPORTED`；
- 每回合在途帧上限 150（30 秒 ÷ 20 ms），到顶先停止接收，不排队。

## 6. 采集与 VAD（VP2）

### 6.1 浏览器侧分工

| 文件 | 职责 | 不做什么 |
|---|---|---|
| `apps/companion_client/web/voice_capture.js` | `getUserMedia`、AudioWorklet 取原始帧、RMS 计算、重采样、VAD 状态判定、按序号回调 Dart | 不发网络请求、不写本地存储、不做身份或环境判断 |
| `apps/companion_client/lib/voice/capture.dart` | 调用上面的 JS，封装成 Dart 异步流 | 不解析音频 |
| `apps/companion_client/lib/voice/voice_turn.dart` | 回合状态机、HTTP 上传、取消与丢弃 | 不做 VAD 判定 |
| `apps/companion_client/lib/main.dart` | 房间里加语音入口与状态显示 | 不含音频逻辑 |

音频轨道生命周期必须与回合状态绑定：进入 `cancelled` 或 `failed` 立即 `track.stop()`，不留后台轨道。

### 6.2 VAD 输出与初值

输出只有五个枚举：`silence`、`speech_candidate`、`speech_active`、`end_candidate`、`uncertain`。`uncertain` 不得折算成前两者。

| 参数 | 初值 | 说明 |
|---|---|---|
| 起始确认 | 连续 3 帧超过噪声底 + 8 dB | 噪声底每 500 ms 用最小值统计更新 |
| 末尾候选 | 连续 600 ms 低于阈值 | 只改界面提示，不封口 |
| 封口 | 末尾候选持续到 1200 ms | 由客户端发 `seal` |
| 前置缓冲 | 200 ms，只在内存 | 起始确认后回补，避免吞首音 |
| 不确定 | 起始帧数恰好 3 且峰值不足噪声底 + 12 dB | 或信噪比低于 6 dB |

以上是 `vad_profile: v1` 的初值，必须写进配置并可版本化。它们是安全假设，不是用户必须适应的规则；调参依据是真机噪声测试，不能凭感觉改。

### 6.3 预热与上传边界

预热帧只在本地判断设备是否出声音，不发送、缓存不超过 200 毫秒。这 200 毫秒只作为**已确认起始的回补内容**进入回合（方案 §3.3「只保留给已确认起始」），除此之外确认起始之前的声音都不进网络。实现时若不做回补，代价是吞掉首音节；做回补则必须证明它没有把零星噪声带进回合。

### 6.4 与打断的关系

本轮没有 TTS，`voice.interrupted` 事件先只作为"用户主动停止"的登记保留，不驱动播放控制。等 50 号上线时再由播放侧消费，不在本轮实现。

### 6.5 取消的优先级

客户端用一个 `AbortController` 管住所有在途请求，用户取消时先置本地状态为 `cancelled`，再中断请求，再发 `cancel`。服务端以先到的 `cancel` 为准，之后同回合的任何 `frames`、`seal` 一律拒绝。事件到达顺序不作保证，状态以服务端读到的 `cancelled` 为准。

## 7. 服务端

### 7.1 模块结构

```
services/voice/
  go.mod
  cmd/voice/main.go                     # 端口、健康检查、CORS、路由
  internal/sessioncheck/sessioncheck.go # 只读校验 app.watch_sessions
  internal/turn/                        # 回合状态机、幂等、过期
  internal/segment/                     # 信封校验、序号、入库、清理
  internal/asr/stub.go                  # 桩
  internal/httpapi/                     # 路由、错误码、响应
```

### 7.2 接线清单

1. `go.work` 加 `./services/voice`，变 9 个模块；
2. 端口 `8086`，与 8080 网关、8081 facts、8082 companion、8083 realtime、8084 privacy、8085 director 并列；
3. 用 `packages/gokit/health` 注册 `/healthz`、`/readyz`、`/version`；
4. 用 `packages/gokit/httpmw.CORS` 挂跨域，`CORS_ALLOWED_ORIGINS` 需加入 Flutter web 开发端口；
5. `Idempotency-Key` 复用现有 `app.idempotency_keys` 表与 `X-Request-Id` 头约定。

### 7.3 会话校验

创建回合时读一次 `app.watch_sessions`：`session_id` 存在、`state = 'active'`。之后不每帧查库。会话在回合进行中被结束，靠 `frames` 前的轻量检查（同一行，可加缓存）拒绝，返回 `VOICE_TURN_NOT_ACTIVE`。

### 7.4 识别桩

环境变量 `VOICE_ASR_MODE`：

| 值 | 封口后返回 | 用途 |
|---|---|---|
| `final_fixed`（默认） | `state=final`，文本固定为"刚才那个判罚是怎么回事" | 走通主路径，且长度接近真实提问 |
| `uncertain` | `state=uncertain`，原因 `low_confidence` | 验证 V7、§4.1 |
| `off` | `state=failed`，错误 `TRANSCRIPT_UNAVAILABLE` | 验证降级路径 |

桩必须走与真识别相同的接口边界，不允许在 handler 里直接返回，否则接真服务时要重写调用方。

### 7.5 清理

- 封口或取消后 60 秒内删除该回合的 `voice_segments` 行（保留删除计数用于诊断）；
- `voice_turns` 行保留 24 小时后清理，用于幂等与报告；
- 不存任何音频字节，不存文本内容（桩返回的文本只在响应里，不落库）；
- 会话结束（`state = 'ended'`）或删除请求发生时，该会话的语音回合立即标记 `cancelled` 并进入清理。

## 8. 接口、事件与错误

### 8.1 路由

| 方法 | 路径 | 幂等键 | 作用 |
|---|---|---|---|
| POST | `/v1/voice-turns` | `operation_id` | 创建协商结果，校验会话 |
| POST | `/v1/voice-turns/{id}/start` | `operation_id` | 进入可上传状态 |
| POST | `/v1/voice-turns/{id}/frames` | `segment_id` + 序号 | 接收一段音频 |
| POST | `/v1/voice-turns/{id}/seal` | `operation_id` | 封口，触发桩 |
| POST | `/v1/voice-turns/{id}/cancel` | `operation_id` | 取消并清理 |
| GET | `/v1/voice-turns/{id}` | 只读 | 读当前状态，不含音频与文本 |

`/adopt` 本轮不实现，路由不注册，请求得到 404。

### 8.2 事件命名

方案里写的是 `voice_turn.capture_changed` 这类两级前缀，但 `events.md` 已登记的是 `voice.interrupted`。统一成一级域 `voice.*`，新增：

`voice.capture_changed`、`voice.transcript_final`、`voice.transcript_uncertain`、`voice.cancelled`、`voice.degraded`。

临时文本主题 `voice.transcript_partial` 本轮不产生（桩不支持流式），登记留到下一阶段。

### 8.3 错误码

沿用方案 6.4 的七条：`VOICE_PERMISSION_REQUIRED`、`VOICE_TURN_NOT_ACTIVE`、`AUDIO_FORMAT_UNSUPPORTED`、`SEGMENT_OUT_OF_ORDER`、`TRANSCRIPT_NOT_FINAL`、`VOICE_TURN_CANCELLED`、`VOICE_RATE_LIMITED`，另加本轮需要的 `VOICE_TURN_EXPIRED`、`TRANSCRIPT_UNAVAILABLE`、`session_not_active`、`session_not_found`、`turn_not_found`、`operation_required`、`retention_not_supported`。

`TRANSCRIPT_NOT_FINAL` 与 `VOICE_PERMISSION_REQUIRED` 本轮只登记不产生，因为还没有 `/adopt` 与真实许可握手；它们的首次使用留到下一阶段。

错误响应不得包含供应商名、配额、风险分数或其它会话信息。

### 8.4 契约版本

`openapi.yaml` 从 1.3.0 升到 1.4.0，新增上述 6 条路径与枚举；`check-contracts.ps1` 必须通过。

## 9. 施工流程

### 9.1 总览

| 阶段 | 交付 | 门禁 | 不通过时 |
|---|---|---|---|
| **VP1** | 迁移 `0013`、`services/voice` 骨架、许可与状态机、音频合同、6 条路由、桩、契约 1.4.0 | `check-contracts`；`acceptance -Stage VP1`；V1–V4 | 停在 VP1，不碰录音 |
| **VP2** | 浏览器录音与 VAD、序号上传、取消优先级、上限与清理、客户端接入 | `acceptance -Stage VP2`；V5、V8、V9、V10 自动；V6、V11、V12 人工 | 停在 VP2，语音入口保持关闭 |

### 9.2 任务卡

#### VP1

| 字段 | 内容 |
|---|---|
| 用户结果 | 点开始会要许可，拒绝后文字照用；给了许可，界面说"正在听"，不点开始就没有任何声音外发 |
| 允许改动 | 迁移 `0013`、新建 `services/voice`、`go.work`、`openapi.yaml`、`events.md`、`glossary.md`、`acceptance.ps1`、新建 `scripts/voice-scenario.ps1` |
| 禁止 | 录音与 VAD；真识别；`/adopt`；TTS；改 `watch_sessions` 字段；改 `text_only` 的取值 |
| 验收 | 空库/已有库迁移各一次；`check-contracts`；`acceptance -Stage VP1`；V1–V4 |
| 停止 | 需要改 0002/0006 的会话模型，或需要新增音频存储介质 |

#### VP2

| 字段 | 内容 |
|---|---|
| 用户结果 | 说一句，点停止，两秒内看到一段可编辑文字；取消后服务器立刻拒收后续帧 |
| 允许改动 | `web/voice_capture.js`、`lib/voice/*`、`main.dart` 的接入点、`services/voice` 的帧处理与清理、`scripts/voice-scenario.ps1` 的场景 |
| 禁止 | 后台收音；预热帧上传；把 `uncertain` 折算成 final；改 VP1 已定的状态转换；引入第三方音频库 |
| 验收 | `acceptance -Stage VP2`；V5、V8、V9、V10 脚本；V6、V11、V12 人工清单加截图 |
| 停止 | 浏览器无法在无第三方插件下取得 16 kHz 单声道帧，或取消后仍观察到迟到帧被处理 |

### 9.3 提示词

```text
[ROLE]
你是语音输入链路的施工助手。只做采集、许可、VAD、分段与回合状态，不碰识别质量、角色台词与声音输出。

[INVARIANTS]
没点开始就没有声音外发；预热帧不上传；停止/取消优先于一切；临时文字不能驱动动作；
音频不落盘；文本不落库；一个会话的回合不能出现在另一个会话。

[SCOPE]
<任务卡允许/禁止>

[ACCEPTANCE]
<任务卡验收 + 一个反例：取消后故意发一帧，必须被拒>

[STOP]
需要音频存储、需要改会话模型、需要引入第三方音频库、或取消优先级无法在客户端与服务端同时成立时，停下来提问。
```

## 10. 门禁、脚本与证据

| 脚本 | 阶段 | 作用 |
|---|---|---|
| `scripts/voice-scenario.ps1 -Case <name>` | VP1/VP2 | 打接口跑单场景，退出码 0/1 |
| `acceptance.ps1 -Stage VP1` | VP1 | 契约、迁移、路由、状态机汇总 |
| `acceptance.ps1 -Stage VP2` | VP2 | 帧序、取消、上限、清理汇总 |
| `docs/acceptance/voice-manual-check.md` | VP2 | 浏览器人工清单（V6、V11、V12） |

`acceptance.ps1` 需要改动三处：`ValidateSet` 加 `VP1`、`VP2`；阶段主体各加一段；报告按既有规则落 `docs/acceptance/{Stage}-{yyyyMMdd}.md`。

**当前状态（2026-11-27）**：`acceptance -Stage VP1` 与 `-Stage VP2` 已接通并各自通过 4/0/0/0。但 VP2 的绿灯**只覆盖服务端子集**：浏览器录音与 VAD 尚未落地，V6、V10、V11 仍需按 `docs/acceptance/voice-manual-check.md` 人工执行。人工项没过之前，VP2 不算完整交付。

自动化场景与人工场景的划分：

| 情境 | 归属 | 方式 |
|---|---|---|
| V1 不点开始无上传 | VP1 | 脚本：起回合前后查库与网络计数 |
| V2 拒绝许可 | VP1 | 脚本：模拟 `permission` 拒绝的创建请求 + 客户端人工确认文案 |
| V3 准备态取消 | VP1 | 脚本：`start` 后立即 `cancel`，断言无 `frames` 记录 |
| V4 停止 | VP2 | 脚本：`seal` 后发 `frames`，断言 4xx |
| V5 电视声不形成动作 | VP2 | 脚本：桩 `uncertain` + 无 `adopt` 路由 |
| V6 编辑不被覆盖 | VP2 | 人工：本阶段无流式临时文本，只验编辑态不被封口结果覆盖 |
| V7 低可信不自动发送 | VP2 | 脚本：桩 `uncertain`，断言无后续状态 |
| V8 结束本场拒迟到帧 | VP2 | 脚本：`end` 会话后发帧，断言拒绝 |
| V9 积压保护 | VP2 | 脚本：连续发超过 150 帧，断言停止接收 |
| V10 重连不自动开麦 | VP2 | 人工：刷新页面，入口为"文字待命" |
| V11 共享设备隔离 | VP2 | 人工：换匿名会话，无旧回合 |
| V12 播放中打断 | 本轮不做 | 留到 50 号 |
| V13 敏感内容取消 | VP2 | 脚本：`cancel` 后查库无文本字段 |
| V14 服务不可达 | VP2 | 脚本：`VOICE_ASR_MODE=off`，断言文字路径仍可用 |

证据：`docs/acceptance/VP1-YYYYMMDD.md`、`VP2-YYYYMMDD.md`、`docs/handover/VP1.md`、`VP2.md`、`docs/acceptance/shots/` 下的人工截图。

反向演练（不通过则不放行）：

1. 取消后再发帧，必须被拒且不入库；
2. 重复 `operation_id` 只产生一次结果；
3. 桩返回 `uncertain` 时，任何路径都不能产生后续动作；
4. 换会话后读不到旧回合；
5. 会话结束后读回合返回过期而非旧文本。

## 11. 风险

| 风险 | 早期信号 | 处置 |
|---|---|---|
| 预热帧悄悄上传 | 网络面板出现起始前的请求 | 客户端断言 + VP1 脚本查库 |
| 取消后仍处理迟到帧 | 日志里取消时间后的帧被入库 | 服务端以 `cancelled` 为准，入库前检查 |
| VAD 被电视声触发 | 空回合比例上升 | 提高起始确认帧数，先降级到 `uncertain` |
| 桩被当成真识别 | 文案里出现"已识别" | 桩响应带 `stub: true`，界面注明演示 |
| 浏览器重采样失真 | 文字质量差但无从判断 | 固定 16 kHz，记录原始设备率用于诊断 |
| `text_only` 语义漂移 | 有人为开语音去改这个字段 | 改注释，明确只约束输出 |
| 人工清单被跳过 | 报告里有脚本结果、无截图 | 报告缺 `shots/` 即视为未验收 |

## 12. 放行与下一步

VP2 全绿后，本轮只证明"采集层可控、取消可靠、文字路径不受影响"。后续按顺序：

1. 真识别供应商选型（语言、成本、是否本地），替换桩，接口不变；
2. 流式临时文本与编辑后发送，实现 `/adopt` 与 `voice.transcript_partial`；
3. 与 50 号接入，实现播放中打断（V12）；
4. 球员与术语词表纠错，版本化并回看误替换；
5. 多端录音（53 号）与端到端延迟预算（48 号）。

## 附录 A：迁移 `0013` 合同级 DDL

```sql
CREATE TABLE IF NOT EXISTS app.voice_turns (
    turn_id          text        PRIMARY KEY,
    session_id       text        NOT NULL REFERENCES app.watch_sessions(session_id) ON DELETE CASCADE,
    state            text        NOT NULL CHECK (state IN
        ('created','active','sealing','review','uncertain','cancelled','failed','expired')),
    capture_state    text        NOT NULL DEFAULT 'requesting' CHECK (capture_state IN
        ('requesting','preparing','capturing','sealing','review','uncertain','failed')),
    format_version   text        NOT NULL DEFAULT 'v1',
    contract_version text        NOT NULL DEFAULT '1.4.0',
    asr_mode         text        NOT NULL DEFAULT 'final_fixed' CHECK (asr_mode IN
        ('final_fixed','uncertain','off')),
    operation_id     text        NOT NULL,
    start_operation_id  text     NULL,
    seal_operation_id   text     NULL,
    cancel_operation_id text     NULL,
    last_sequence    integer     NOT NULL DEFAULT 0 CHECK (last_sequence >= 0),
    created_at       timestamptz NOT NULL DEFAULT now(),
    expires_at       timestamptz NOT NULL,
    started_at       timestamptz NULL,
    sealed_at        timestamptz NULL,
    cancelled_at     timestamptz NULL,
    UNIQUE (session_id, operation_id)
);

CREATE TABLE IF NOT EXISTS app.voice_segments (
    turn_id         text        NOT NULL REFERENCES app.voice_turns(turn_id) ON DELETE CASCADE,
    segment_id      text        NOT NULL,
    sequence        integer     NOT NULL CHECK (sequence > 0),
    audio_offset_ms integer     NOT NULL CHECK (audio_offset_ms >= 0),
    duration_ms     integer     NOT NULL CHECK (duration_ms BETWEEN 20 AND 60),
    format_version  text        NOT NULL,
    capture_state   text        NOT NULL,
    received_at     timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (turn_id, segment_id),
    UNIQUE (turn_id, sequence)
);

COMMENT ON TABLE app.voice_turns IS '语音回合元数据；不存音频、不存文本';
COMMENT ON TABLE app.voice_segments IS '分段技术摘要，封口或取消后 60 秒内删除';
```

清理作业：`voice_segments` 按 `received_at` 淘汰，`voice_turns` 按 `created_at` 保留 24 小时。二者都由服务启动时的后台任务执行，不依赖外部调度。

## 附录 B：需要新建或改动的文件清单

```
新增  services/voice/**                                  （模块、路由、状态机、桩、清理）
新增  infrastructure/database/migrations/0013_voice_turns.sql
新增  apps/companion_client/web/voice_capture.js
新增  apps/companion_client/lib/voice/{capture.dart,voice_turn.dart}
新增  scripts/voice-scenario.ps1
新增  docs/acceptance/voice-manual-check.md
改动  go.work                                            （加 ./services/voice）
改动  packages/contracts/openapi/openapi.yaml             （1.3.0 → 1.4.0，6 条路径）
改动  packages/contracts/events/events.md                 （voice.* 五个主题）
改动  packages/contracts/domain/glossary.md               （3 个术语 + session_id 说明）
改动  apps/companion_client/lib/main.dart                 （语音入口与状态；改掉"不请求麦克风"那句）
改动  apps/companion_client/README.md                     （同上）
改动  infrastructure/database/migrations/0003_session_controls.sql 的注释（不改取值）
改动  scripts/acceptance.ps1                              （ValidateSet + 两个阶段）
改动  .env.example                                        （VOICE_ASR_MODE、CORS 端口）
```

`0003` 的注释改动只能改 `COMMENT ON COLUMN`，不得改已应用迁移的语义。若迁移系统不允许重跑历史文件，则在 `0013` 里用一条新的 `COMMENT ON` 覆盖。

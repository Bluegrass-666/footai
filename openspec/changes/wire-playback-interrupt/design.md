# Design

## Context

见 `proposal.md` 的 Why。实现现状：

- `services/director/internal/playback` 已有 `idle/armed/playing/stopped/ended/blocked` 六态、合法迁移校验、控制版本落后拒绝（`409 stale_control_version`）与 `playback.changed` 的结构化日志；`GET/POST /v1/playback/{session_id}` 可用，但用户端没有调用。
- 用户端的 `AudioPlayer`/`AudioSink` 只做播放与本地停止；Web 实现在页面不可见时停止播放器，但没有回调通知上层。`AskPanel._stop()` 在播放中只本地静音，不通知任何服务。
- 回合 SSE 在最后一段 `audio.ready` 后收尾，播放阶段没有可用的回合流。
- `audio.ready` 不携带语音包产生时的控制版本；用户端持有会话当前 `controlVersion`。

## Goals / Non-Goals

**Goals:**

- 播放状态有真实上报路径：`armed → playing → ended/stopped`，用户停止、关闭声音、切后台、结束本场四条路径都能在 3 秒内让 director 读到 `stopped`。
- 开始播放前向 director 复核；不可达、`blocked`、控制版本落后时不出声。
- 上报失败不影响本地静音与文字；失败关闭只作用于“要不要开始播放”。

**Non-Goals:**

- 不把 `playback.changed` 送进回合 SSE 或新增长连接（55 号）。
- 不在 director 里重读事实、会话或音频字节；播放前复核只覆盖 director 自己持有的状态与控制版本。
- 不新增持久化；director 重启回到 `idle`。
- 不改合成、拆句、资格判定与 `audio.ready` 合同。

## Decisions

### 1. 用户端直连 director，不经 companion

客户端用新增的 `DIRECTOR_BASE_URL` 直接调用既有 `GET/POST /v1/playback/{session_id}`。替代方案是经 companion 转发并在回合 SSE 发事件：需要新端点、跨服务调用，还要把回合流延长到播放结束；收益只是把事件放进一个可能已经关闭的流。CP3 选直连，最小且职责清晰。

### 2. 失败关闭：复核不通过就不播放

开始播放前 `GET` director；网络错误、`blocked`、以及 `POST armed` 返回 `409`（控制版本落后或非法迁移）都视为不通过：不播放该段，保留文字与输入框。替代方案是本地优先继续播放，只在日志告警；这会让“无法确认资格”时仍然出声，违背 CP3 的 L1 降级，故不采用。

### 3. 上报点放在用户端，状态含义由调用方给出

| 时机 | 上报 | 说明 |
|---|---|---|
| `audio.ready` 被接受、开始播放前 | `armed` | 带 `turn_id`、会话当前 `control_version` |
| 浏览器 `playing` 事件 | `playing` | 由播放器回调触发，不是 `play()` 返回 |
| 最后一段自然播完 | `ended` | 队列为空且期间没有停止动作 |
| 用户停止 / 关闭声音 / 切后台 / 结束本场 | `stopped` | 本地先静音，再尽力上报，不等确认 |

停止原因不进入 director 的枚举，只用 `reason` 记录 `user_stop` / `voice_off` / `hidden` / `session_ended`。`stopped` 与 `ended` 不复用，保持既有状态机语义。

### 4. 播放器回调扩展

`AudioSink` 增加 `onPlaying` 与 `onHidden` 回调：前者在真正出声时触发，后者只在页面不可见导致播放器自行停止时触发；显式 `stop()` 不触发。停止原因由面板给出（用户停止、关闭声音、结束本场、可见性），因为只有面板知道动作来源；Web 实现只负责报告 `hidden`。`AudioPlayer` 透传。`AskPanel` 持有 `PlaybackReporter`（默认空实现，房间页注入 HTTP 实现，测试注入假实现）；`_playNext()` 的自然结束上报 `ended`，`_stop()`、`didUpdateWidget(voiceAllowed=false)`、`_abortForEnded()`、`onHidden` 上报 `stopped`。

### 5. `playback.changed` 在 CP3 只写 director 日志

沿用 `LogPublisher`，不新增推送通道。用户端看到的是自己的播放状态与状态行，不依赖该事件。`audio-playback` 的“事件可观测”要求随之改为“director 日志可断言”；等 55 号实时通道落地再补用户可见送达。CP3 施工设计 §2.3 需要同步这句话。

### 6. 控制版本取会话当前值，不扩展 `audio.ready`

`audio.ready` 不加字段。用户端用会话当前的 `controlVersion` 上报；如果音频产生后版本已推进，取音频时 `services/tts` 会返回 410，播放器拿不到字节，自然不出声。director 的 `armed` 记录可能短暂领先于音频作废，属于可接受的状态噪声；它不构成播放许可。

### 7. director 复用既有 CORS 中间件

用户端从 5173 跨源调用 8085。director 之前只有日志中间件，浏览器能发出 GET 但读不到响应，`beforePlay` 会按不可达失败关闭。给 director 挂上 `httpmw.CORS(cfg.CORSOrigins)`，与 gateway/companion/tts 一致；CORS 允许的来源沿用 `.env.local` 的本地开发清单。

## Risks / Trade-offs

- [director 故障导致本来能放的声音被放弃] → 接受：CP3 L1 失败关闭；文字、输入与停止始终可用。状态行不提示“没声音”的具体原因。
- [上报失败导致服务端状态停在 `playing`] → 本地静音已生效；下一次上报或会话结束会覆盖；不重试风暴。
- [切后台的回调在移动端与 Web 不一致] → 本轮只覆盖 Web 可见性；移动端壳在 53 号补，接口已留 `onStopped(reason)`。
- [多标签页同时播放同一会话] → director 以会话为键，后到的合法迁移覆盖先到；非法迁移被拒绝。本轮不处理多标签页协调。
- [`playback.changed` 用户不可见] → 接受并修改规格；用户端本地状态是反馈，55 号再补实时送达。

## Migration Plan

- 无数据库迁移；director 状态只在内存。
- 回退：移除用户端上报与播放前复核即可回到当前的“本地静音、服务端无状态”；director 与合成链路不受影响。
- 上线顺序：先发 director（无需改动）→ 再发用户端；能力仍由 `VOICE_CAPABILITY` 控制，默认 `off`。

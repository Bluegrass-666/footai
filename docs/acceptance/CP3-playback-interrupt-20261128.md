# CP3 播放中打断与 director 收敛（V3）

- 日期：2026-11-28
- 关联：`wire-playback-interrupt`；CP3 完成定义第 3、6、8 项
- 结论：**通过**。播放中停止后本地同步静音，director 在 **104ms** 内读到 `stopped`（门为 3 秒）；director 不可达时不出声、不取音频字节；语音能力关闭时不发任何播放上报；共享显示下没有声音入口，也不发起播放。

## 环境

| 项 | 值 |
| --- | --- |
| gateway | 8080，`VOICE_CAPABILITY=local`（仅本次启动；默认仍为 `off`） |
| facts | 8081 |
| companion | 8082，`COMPANION_LLM_MODE=live`（`deepseek-chat`）+ 合成入口 8087 |
| tts | 8087，`TTS_MODE=local`，引擎 8088 |
| director | 8085，播放状态只驻内存 |
| 用户端 | Flutter web，`MEASURE=true`，`DIRECTOR_BASE_URL=http://127.0.0.1:8085` |
| 浏览器 | Chrome 有头，`--autoplay-policy=no-user-gesture-required --disable-backgrounding-occluded-windows --disable-renderer-backgrounding --disable-features=CalculateNativeWinOcclusion` |
| 合成引擎 | `Fun-CosyVoice3-0.5B` 常驻，参考音 `zero_shot_prompt.wav` |

测试场次为一次性合成比赛 `m-voice-measure`（1:0，已确认 `match_stage` 与 `goal_event`），不是产品数据。

## 1. 播放中停止（真实浏览器）

- 会话：`3ca61b5a5e8716e568e837fb87d0ba05`；问题「主队还会进球吗」。
- 回答：67 字，拆成 **3 段**；首段开始播放后立刻点「停止」。

时间线（director 日志）：

| 时刻 | 事件 |
| --- | --- |
| 14:45:57.234 | `playback.changed` `armed`，原因 `eligible`，控制版本 2 |
| 14:45:57.290 | `playback.changed` `playing` |
| 14:45:57.347 | `playback.changed` `stopped`，原因 `user_stop` |

- 从 `playing` 到 `stopped`：**57ms**；脚本从点击后轮询到 `stopped`：**104ms**。
- 本地静音在点击处理里同步执行（`_player.stop()`），停止后没有新的 `playing` 标记；界面显示「已静音」，正文保留。
- 剩余两段仍在服务端合成（tts 日志 14:45:58.807、14:46:01.015 两次 202），但不再下发播放事件；没有补播。
- 截图：`docs/acceptance/shots/CP3-playback-stop.png`

## 2. director 不可达

停掉 director 后再问「现在比分多少」：

- 文字正常出现，`audio.ready` 也到达；用户端读取 director 失败后**不播放**。
- 页面没有任何 `/v1/speech/{id}/audio` 请求（0 次）；只有一次失败的 `GET /v1/playback/{session}`。
- 没有 `playing` 标记，界面没有「正在说话」；输入框可用。
- 截图：`docs/acceptance/shots/CP3-playback-director-down.png`

## 3. 语音能力关闭（默认路径）

`VOICE_CAPABILITY` 未设置启动 gateway：

- 新会话读取为 `text_only=true`、`voice_capability=off`。
- 问一句后只有 `text_visible`，没有 `audio.ready`、没有任何 `/v1/playback` 或音频请求。
- 与 `VOICE_CAPABILITY` 默认 `off` 一致。

## 4. 切后台与结束本场

这两条由 Flutter widget 测试覆盖：

- 切后台：`onHidden` → 本地静音 → `stopped(hidden)`，重复回调只上报一次；
- 结束本场：`stopped(session_ended)`，队列清空；
- 关闭声音：`stopped(voice_off)`；
- 停止后迟到的 `audio.ready` 被丢弃。

真实浏览器的「切后台」与「结束本场」两条未单独跑（见未验证）。

## 5. 共享显示（能力开启）

- 会话 `7a17d3ec5cda12f6a732c1b54cdcc191`：`display_mode=shared`、`voice_capability=local`、`text_only=false`。
- 房间页没有「声音」开关；只读行显示「本场声音 / 投屏时本场不出声；回到个人显示后可再打开声音」，不再显示「本版本没有声音输出，已固定开启」。
- `voiceAllowed=false`：`AskPanel` 忽略 `audio.ready`，不发起播放；服务端仍强制合成 409、读取音频 403（tts 单测与 ct6）。
- 截图：`docs/acceptance/shots/CP3-shared-display-voice.png`
- 过程中发现：共享显示的会话投影漏了 `voice_capability`，用户端把“共享显示”误判成“能力关闭”，于是显示固定仅文字的说明。已把该字段加入共享白名单（部署能力，不是私人资料），并补了投影单测。

## 过程中补的两处

1. 用户端跨源调用 director 时，浏览器拿不到 `GET /v1/playback` 的响应（director 之前没有 CORS 中间件）。已给 director 挂上既有 `httpmw.CORS`，与其它服务一致；补后 `armed` 上报成功。
2. 共享显示的会话投影漏了 `voice_capability`；已加入白名单并补单测，用户端能区分“能力关闭”与“共享显示静音”。

## 命令

```powershell
pwsh scripts/dev-up.ps1
docker compose --env-file .env.local -f infrastructure/compose/compose.yaml run --rm migrate

# 服务（本机组合）
# gateway:   GATEWAY_ADDR=127.0.0.1:8080 VOICE_CAPABILITY=local
# facts:     FACTS_ADDR=127.0.0.1:8081
# companion: COMPANION_LLM_MODE=live COMPANION_TTS_URL=http://127.0.0.1:8087
# tts:       TTS_MODE=local TTS_ENGINE_URL=http://127.0.0.1:8088
# director:  DIRECTOR_ADDR=127.0.0.1:8085（不设 VOICE_CAPABILITY 时默认关闭）

cd apps/companion_client
flutter build web --dart-define=MEASURE=true `
  --dart-define=GATEWAY_BASE_URL=http://127.0.0.1:8080 `
  --dart-define=FACTS_BASE_URL=http://127.0.0.1:8081 `
  --dart-define=COMPANION_BASE_URL=http://127.0.0.1:8082 `
  --dart-define=DIRECTOR_BASE_URL=http://127.0.0.1:8085 `
  --no-web-resources-cdn
```

## 未验证

1. 真实浏览器里的「切后台 / 结束本场」两条，只做了 widget 测试；移动端壳（53 号）未覆盖。共享显示已在真实浏览器验证。
2. 多标签页同时播放同一会话；director 以会话为键，后到的合法迁移覆盖先到。
3. 真实喇叭/耳机的物理延迟；本轮只证明本地停止调用与 director 收敛。
4. 停止后剩余段仍会合成（无声音、无下发），是算力浪费，不是用户可见缺陷；是否取消在途合成留待后续。
5. `playback.changed` 仍不进用户可见实时通道，属 55 号。

# CP3 真模型语音复测（打开声音前置）

- 日期：2026-11-28
- 关联：`enable-voice-opt-in` 3.1；`recover-speech-after-cooldown` 3.1 / 3.2
- 口径：正文画到屏幕上（`text_visible`）→ 第一段音频开始播放（`playing`）
- 结论：**通过**。10 轮全部是真模型回答；9 轮有声，文字→首声 min 1154 / **p50 1609** / max 2560ms，预算 3000ms。唯一一轮无声是一次引擎 2.9 秒自检超时，文字与后续轮次不受影响。

## 环境

| 项 | 值 |
| --- | --- |
| GPU | RTX 5060 8G，驱动 610.88 |
| 引擎 | `Fun-CosyVoice3-0.5B` 常驻，端口 8088，启动热身两句 |
| 参考音 | `asset/zero_shot_prompt.wav`（274Hz 女声） |
| gateway | 8080，`VOICE_CAPABILITY=local`（仅本次启动时设置，未改默认） |
| facts | 8081 |
| companion | 8082，`COMPANION_LLM_MODE=live`（`deepseek-chat`）+ `COMPANION_TTS_URL=http://127.0.0.1:8087` |
| tts | 8087，`TTS_MODE=local`，3 秒服务超时，队列 4 |
| 用户端 | Flutter web，`--dart-define=MEASURE=true`，指向 8080 / 8081 / 8082 |
| 浏览器 | Chrome 有头模式，`--autoplay-policy=no-user-gesture-required --disable-backgrounding-occluded-windows --disable-renderer-backgrounding --disable-features=CalculateNativeWinOcclusion` |

## 方法

1. 造一场一次性的比赛 `m-voice-measure`（1:0，`confirmed_slots` 为 `match_stage` 与 `goal_event`），只用于让事实门有可引用的已确认槽位；不是产品数据，测后仍留在本机开发库，便于复看。
2. 建访客会话，通过控制接口把 `text_only` 切到 `false`（与用户点"声音"开关走同一接口）。
3. 浏览器逐轮输入 10 个短问题并点发送；每轮清空 `window.__ttsMarks`，等最后一段播完再发下一句。
4. 逐轮读取 `text_visible`、`audio_event`、`playing`、`segment_ended`、`audio_ended`，并用 SSE 原文核对 `reply.ready` 类别与段数。

## 数据

| # | 提问 | 类别 | 字数 | 段数 | 文字可见 | 首次播放 | 文字→首声 |
| --- | --- | --- | ---: | ---: | ---: | ---: | ---: |
| 1 | 现在比分多少 | fact_answer | 20 | 2 | 636 | 1872 | 1236 |
| 2 | 谁领先 | fact_answer | 13 | 2 | 657 | 1811 | 1154 |
| 3 | 比赛进行到第几分钟了 | fact_answer | 25 | 2 | 587 | 2534 | 1947 |
| 4 | 刚才那个进球算了吗 | fact_answer | 25 | 2 | 892 | 3452 | 2560 |
| 5 | 主队还会进球吗 | fact_answer | 38 | 3 | 675 | 2539 | 1864 |
| 6 | 现在什么情况 | fact_update | 25 | 3 | 589 | 1962 | 1373 |
| 7 | 现在几比几 | fact_answer | 20 | 2 | 698 | 1992 | 1293 |
| 8 | 哪个队进球了 | fact_answer | 24 | 3 | 613 | 2514 | 1902 |
| 9 | 进球发生在第几分钟 | fact_answer | 15 | 0 | 568 | — | —（504 `speech_timeout`） |
| 10 | 比分是多少 | fact_answer | 20 | 2 | 787 | 2396 | 1609 |

统计（9 次有声）：

| 值 | 毫秒 |
| --- | ---: |
| min | 1154 |
| **p50** | **1609** |
| max | 2560 |
| 超 3000ms | 0 |

- 正文从发送到可见：568–892ms（真模型 + 事实门）。
- 段数：2 段 6 次，3 段 3 次，无声音 1 次。
- 有声率：9/10（90%），未高于两成，`recover-speech-after-cooldown` 3.2 不必升级处置。

## 唯一一次无声（第 9 轮）

- 15 字回答，第一段 `POST /v1/speech` 2907ms 返回 `504 speech_timeout`（引擎 2.9 秒自检）。
- 文字正常显示；该轮没有 `audio.ready`；本场未进入冷却（连续失败只有 1 次），第 10 轮恢复有声。
- 与冷却变更的目标一致：单次超时不再把整场永久转无声。

## 冷却恢复的现场观察

复测结束后补测一段 3 段回答时，碰到连续三次合成失败（1 次 504 加 2 次 502），本场按设计进入 30 秒冷却并发出 `session.degraded`（`speech_cooldown`）。冷却到期后再问「现在什么情况」，同一会话恢复出声：3 段，首声 1749ms。这条现场数据补上了 `recover-speech-after-cooldown` 1.2 的真实链路证据。

## 段间听感（人工）

- 对象：冷却恢复后的一轮 3 段回答「现在什么情况」。
- 判定人：负责人；时间 2026-11-28。
- 结论：**可接受**，衔接不突兀，未听出吞字。
- 性质：单人、单次、主观判断，不是 MOS 评分；样本不是最终授权音色。

## 过程中修掉的三处（否则本轮跑不出真模型回答）

1. **事实声明字段漂移**：模型把 `confirmed_slots` 里的 `summary`/`minute` 抄进 `fact_claims`，而 `llm.Parse` 用 `DisallowUnknownFields`，导致 9/10 轮整轮降级。提示词改为「fact_claims 每一条只能有 slot 与可选的 value」。
2. **`follow_up` 类型漂移**：模型偶尔输出 `false`/`null`，`Reply.FollowUp` 是字符串，解析失败。新增可接受非字符串的 `FollowUp` 类型，非字符串按 `none` 处理，并补单测。
3. **降级回合提前关流**：`session.degraded`（生成失败）会让 SSE 在 `reply.ready` 后收尾，已合成的音频不下发。改为只有 `speech_failed` / `speech_cooldown` 才收尾；生成失败继续等 `audio.ready`，并补单测。

## 命令

```powershell
# 依赖
pwsh scripts/dev-up.ps1
docker compose --env-file .env.local -f infrastructure/compose/compose.yaml run --rm migrate

# 引擎（按本机路径）
pwsh services/tts/engine/run.ps1 `
  -Venv <CosyVoice 仓库>\.venv `
  -Repo <CosyVoice 仓库> `
  -ModelDir <模型目录> `
  -PromptWav <参考音 wav>

# 服务（本机实测用的环境变量组合）
# gateway:    GATEWAY_ADDR=127.0.0.1:8080 VOICE_CAPABILITY=local
# facts:      FACTS_ADDR=127.0.0.1:8081
# companion:  COMPANION_LLM_MODE=live COMPANION_TTS_URL=http://127.0.0.1:8087
# tts:        TTS_MODE=local TTS_ENGINE_URL=http://127.0.0.1:8088

# 用户端
cd apps/companion_client
flutter build web --dart-define=MEASURE=true --no-web-resources-cdn
python -m http.server 5173 --bind 127.0.0.1   # 在 build/web 下
```

测量脚本与原始 JSON 只在本机临时目录，未随仓库提交（含真实模型输出，按"不保存用户内容"默认不落地）。

## 仍未验证

1. 参考音授权的书面依据（3.3）。
2. 并发与长时间稳定性；真机喇叭 / 蓝牙耳机的额外延迟。
3. 本轮为让事实门可跑通，造了合成比赛与已确认槽位；仅用于门禁，仍留在本机开发库，不作为产品数据。

## 回退

- 能力回退：启动 gateway 时不设 `VOICE_CAPABILITY`（默认 `off`），`text_only=false` 重新返回 409，已有会话按仅文字呈现。
- 代码回退：`services/companion/internal/llm/llm.go`（提示词、`FollowUp`）与 `services/companion/internal/httpapi/api.go`（`speechUnavailable`）。

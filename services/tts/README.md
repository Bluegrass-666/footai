# tts — 语音合成服务

## 目的

把一句已通过门禁的定稿文字变成一段可播放音频，并且只在这段音频仍然合格时才交给用户端。

**不解决**：对话编排与门禁（属 companion）、播放状态（属 director）、音色选型与听感验收。

## 合同

- `POST /v1/speech`：只接受 `voice_policy=voice_optional`、会话活动、控制版本一致、`display_mode=personal` 的回合；同一 `turn_id` 幂等，返回同一 `speech_id`。
- `GET /v1/speech/{id}/audio?session_id=`：只在音频未过期、会话仍活动、控制版本未变、非共享显示时返回字节；共享显示 403，过期或失效 410。
- 音频只驻内存（TTL 120 秒、容量 64 条），不落盘、不进对象存储、不进日志。
- 单次合成硬超时 12 秒，队列上限 4，满载直接 502，不排队。首声预算：本轮两路演示口径 8 秒（产品目标仍是 3 秒）。
- 同一部署同一时刻最多两个语音会话出声：第三个会话返回 `409 voice_in_use`，不建任务、不占引擎；同一会话多段续租。租约 15 秒无请求后过期，换人最多等一个窗口。槽位数可用 `TTS_VOICE_SLOTS` 覆盖（默认 2）。
- `TTS_MODE=off|stub|local`：`off` 关闭；`stub` 产出等长静音；`local` 通过独立引擎（`TTS_ENGINE_URL`）合成，缺地址拒绝启动（退出码 2）。
- `local` 模式下 `/readyz` 的 `model` 项探测引擎健康；引擎不可达时服务不就绪，但 `/healthz` 仍 200。

事件 `audio.ready` 由 companion 在第二次资格核对后发出；本服务不直接推送。

## 场景验收

| 情境 | 期望 |
|---|---|
| 仅文字的会话 | 合成请求 409，不建立任务 |
| 同一回合重复请求 | 返回同一 `speech_id`，只有一次合成记录 |
| 共享显示 | 读取音频 403，不返回字节 |
| 会话结束 / 控制版本变化 | 读取音频 410 |
| 合成超时或队列满 | 504 / 502，文字不受影响 |
| 桩模式 | 音频时长与字数匹配（±20%），波形为静音 |

## 运行入口

```powershell
# 依赖：本机无外部依赖；需要 gateway 在读会话状态
$env:APP_ENV='local'; $env:TTS_ADDR='127.0.0.1:8087'
$env:TTS_MODE='stub'; $env:TTS_GATEWAY_URL='http://127.0.0.1:8080'
go run ./services/tts/cmd/tts

# local：先按 engine/README.md 起引擎，再指过去
$env:TTS_MODE='local'; $env:TTS_ENGINE_URL='http://127.0.0.1:8088'
go run ./services/tts/cmd/tts

# 门禁
go test ./services/tts/...
```

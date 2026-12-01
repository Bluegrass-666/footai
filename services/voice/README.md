# voice — 语音回合与转写入口

## 目的

接收用户**主动开始**的一段语音，把它变成一段候选文字交给对话层；音频只用于本次识别，不落盘、不成为事实、不进入角色表达。

**不解决**：真识别模型（当前为桩或本地引擎接入）、对话编排与许可检查（属 companion）、播放与合成（属 tts / director）、公共事实。

## 合同

- `POST /v1/voice-turns`：创建一个语音回合，绑定本场会话；用户未明确开始前不接收音频。
- `POST /v1/voice-turns/{id}/start` → `frames` → `seal`：开始、分段上传、封口；`seal` 返回候选文字。
- `POST /v1/voice-turns/{id}/cancel`：取消并清理分段，不产生候选文字。
- `POST /v1/voice-turns/{id}/adopt` 与 `GET /v1/voice-turns/{id}/events`：采纳候选与读取回合事件。
- `GET /v1/voice-turns/{id}`：读取当前状态。
- **不保存音频字节**：分段只留技术摘要（时长、序号、状态），封口或取消后由服务清理。
- 回合去重靠 `(session_id, operation_id)` 唯一约束；重复创建返回同一回合。
- `VOICE_ASR_MODE=off|final_fixed|stub|uncertain|engine`；空值按 `final_fixed` 处理，`engine` 需要 `ASR_ENGINE_URL`，非法值拒绝启动（退出码 2）。

## 场景验收

| 情境 | 期望 |
|---|---|
| 正常 | 创建 → 开始 → 分段 → 封口 → 得到候选文字；回合状态可读 |
| 取消 | 取消后分段被清理，不产生候选文字，也不影响本场控制 |
| 重复创建 | 同一 `operation_id` 只返回一个回合 |
| 结束后 | 已结束的会话不再接受新回合 |
| 无音频残留 | 数据库与日志中没有音频字节或转写原文 |

验证入口：`scripts/voice-scenario.ps1`、`scripts/voice-asr-scenario.ps1`、`acceptance.ps1 -Stage VP1..VP3`。

## 运行入口

```powershell
go build ./services/voice/...
go test ./services/voice/...

# 健康契约（默认端口 8086）
pwsh scripts/check-services.ps1 -Services voice
pwsh scripts/voice-scenario.ps1
```

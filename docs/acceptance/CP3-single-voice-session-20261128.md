# CP3 单路语音准入验收

- 日期：2026-11-28
- 关联：`add-single-voice-session`；MVP 小范围多人、同一时刻只一个会话出声
- 结论：**通过**。A 会话出声时 B 只收到文字与说明；租约过期后 B 可出声。CP3 门禁重跑 4/4。

## 环境

gateway 8080（`VOICE_CAPABILITY=local`）、facts 8081、companion 8082（真模型 + 合成入口）、tts 8087（`TTS_MODE=local`，租约 15 秒）、引擎 8088、Flutter web。

## 1. 两个真实会话（接口）

| 步骤 | 结果 |
| --- | --- |
| A 会话（`606b7bcf…`）问一句 | `reply.ready` 后收到 `audio.ready`，A 持有租约 |
| B 会话（`f2f98583…`）立刻问一句 | `reply.ready` 正常；收到 `session.degraded`，原因 `voice_in_use`；**没有** `audio.ready` |
| 等 20 秒后 B 再问 | 收到 `audio.ready`，B 接管 |

tts 侧对应一条 `409`（`voice_in_use`），companion 日志「声音被其他会话占用，本回合仅文字」。

## 2. 浏览器状态行

B 会话在浏览器里提问（A 先占住租约）：

- 正文正常显示：「目前主队1比0领先。」
- 状态行：「另一位正在使用声音，本句只有文字。」
- 没有「正在说话」，发送可用；不弹窗。
- 截图：`docs/acceptance/shots/CP3-voice-in-use.png`

## 3. 最终门禁重跑

`acceptance.ps1 -Stage CP3 -ProductDocsRoot product/docs`：

- 契约、红线、三处词汇：通过
- `companion-tts-scenario.ps1 -Case all`：6 项通过（ct7 p50 2317ms，WAV=True）
- 结果：**通过 4 / 失败 0 / 未配置 0**；报告 `docs/acceptance/CP3-20261128.md`

单元与前端：

- `go test ./services/tts/... ./services/companion/... ./services/gateway/... ./services/director/...` 通过
- `flutter test` 64 个用例通过；`flutter analyze` 无问题
- `openspec validate --strict` 通过

## 未验证 / 限制

1. 租约只在单个 tts 进程内有效；MVP 单实例，扩容前要换共享租约。
2. 换人最多等 15 秒；用户停止没有显式释放。
3. 多标签页、移动端未纳入。
4. 浏览器截图中的 B 会话曾被误点到「声音」开关（控制版本 v3→v4），已重新打开声音后复测；不影响结论。

## 命令

```powershell
# 服务组合同 CP3-voice-real-20261128.md；tts 保持 TTS_MODE=local
# 两会话检查与浏览器脚本为一次性脚本，未入库
pwsh scripts/acceptance.ps1 -Stage CP3 -ProductDocsRoot product/docs
```

# add-log-field-gate 验收交接

- 日期：2026-12-01
- 分支：`spec/security-drills`
- 变更：`openspec/changes/add-log-field-gate/`（58 号 W5）

## 白名单与维护

- 白名单位于 `scripts/check-log-fields.ps1` 顶部 `$AllowedKeys`；
- 新增日志键必须在同一提交里登记，否则检查失败；
- 当前键：`actions/addr/base/duration_ms/err/event/fails/hint/kind/method/mode/operators/path/request_id/route/scope/segments/signal/state/status/turns/url`。

## 值禁区

脚本拒绝值参数中出现：会话 ID、`body`、`content`、`transcript`、`audio`、`token`、`authorization`、`cookie`、`code`、`payload`、`X-Watch-Session` 等标识符。需要关联时使用 `request_id`。

已修复的既存违规：tts 合成失败日志原先把完整会话 ID 写进日志，现改为 `request_id` + `fails`。

## request_id 与传播范围

- 中间件生成或沿用 `X-Request-Id`，写回请求头、响应头与 context；
- `httpx.WriteError` 优先读请求头、其次读 context，错误体不再出现空值；
- 8 个站内客户端文件、13 处出站请求调用 `httpx.PropagateRequestID`：companion（facts/gateway/recall/tts）、director/source、gateway/factsclient、realtime/gateway、tts/session；
- **外部模型与 ASR engine 不传播**，避免把关联标识发到供应商。

## 验证记录

| 检查 | 结果 |
|---|---|
| `go test ./packages/gokit/logging/ ./packages/gokit/httpx/` | 通过 |
| 检查脚本自测（未知键/会话 ID/正文/合法键） | 违规 3 项退出 1；合法样本退出 0 |
| `pwsh scripts/check-log-fields.ps1`（仓库） | 通过，120 个文件 |
| 全部服务构建 | 通过 |
| `acceptance -Stage D6` | 6/6 |
| `acceptance -Stage D7` | 15/15 |

## 已知局限

- 检查脚本是源码扫描，不做完整 Go 语法分析；多行或非常规写法可能漏扫，兜底仍是代码评审。
- 尚未接入 `acceptance.ps1`；`SEC2` 门禁接线属 W7。
- 契约版本不变（请求/响应形状没有变化）。

## 回退方法

还原 `logging`、`httpx`、8 个客户端与 tts 日志即可；检查脚本可单独停用而不影响运行时。回退后错误体 `request_id` 会重新出现空值，跨服务不再串联。

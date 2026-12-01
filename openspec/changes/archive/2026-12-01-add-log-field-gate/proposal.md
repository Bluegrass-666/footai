# Proposal

## Why

"日志不记录正文"目前只是约定：没有白名单，也没有自动检查，任何一次新加的日志调用都可能在无人注意时把会话 ID、正文或转写写进去。实际已经有两处证据：tts 合成失败日志把完整会话 ID 写进了日志；请求中间件生成了 `request_id`，却没有写回请求或 context，错误响应里的 `request_id` 经常是空的，服务之间也完全不传播。58 号施工设计 W5 要求的正是"字段白名单 + 自动断言 + request_id 串联"。

## What Changes

- 中间件把生成的 `request_id` 写回请求头与 `context`；新增 `logging.WithRequestID` / `logging.RequestID`。
- `httpx.WriteError` 从请求或 context 取同一个 `request_id`，修掉空值。
- 仓库内服务间 HTTP 客户端统一转发 `X-Request-Id`；**不向外部模型/ASR 供应商发送**。
- 移除 tts 日志里的完整会话 ID，改用 `request_id` 关联。
- 新增 `scripts/check-log-fields.ps1`：
  - 扫描所有 `logger.*` 与 `slog.*` 调用的键，必须在白名单内；
  - 扫描值参数，禁止会话 ID、正文、转写、音频、凭据等标识符；
  - 新增键必须同提交更新白名单，未更新即失败。
- 增加 Go 单测：中间件写回与 context、错误体 request_id、传播辅助函数。
- 不改接口形状、不改 `FEATURE_*`、不新增数据表；契约版本不动。

## Capabilities

### New Capabilities

- `observability-fields`: 日志字段白名单、request_id 生成与传播、值禁区与提交前自动断言。

### Modified Capabilities

无。

## Impact

- `packages/gokit/logging`：中间件写回与 context 辅助。
- `packages/gokit/httpx`：错误体取 request_id。
- `services/*` 的 10 个站内 HTTP 客户端文件：转发请求号（外部 LLM/ASR 除外）。
- `services/tts/internal/httpapi/api.go`：移除会话 ID 日志。
- `scripts/check-log-fields.ps1`（新建）与对应单测。
- `docs/handover/add-log-field-gate.md`：白名单、例外与回退。
- 不接线到 `acceptance.ps1`（SEC2 门禁属 W7）。

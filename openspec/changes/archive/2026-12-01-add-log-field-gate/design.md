# Design

## Context

- `packages/gokit/logging.Middleware` 读取或生成 `X-Request-Id`，只写到**响应**头；既不写回请求，也不放进 context。
- `httpx.WriteError` 从请求头取 request_id；由于中间件没写回，错误体里的值经常是空字符串。
- 19 处站内 HTTP 调用分布在 10 个客户端文件：companion（facts/gateway/recall/tts）、director/source、gateway/factsclient、realtime/gateway、tts/session；另有 external LLM 与 ASR engine 两个出站方向。
- `services/tts/internal/httpapi/api.go:317` 把完整会话 ID 写进日志，违反"凭据不落日志"。
- 120 处日志调用，键的自由度很高，没有任何自动检查。

## Goals / Non-Goals

**Goals:**

- 一次请求的错误体、日志与站内跨服务调用使用同一个 request_id。
- 日志键有白名单、值有禁区，提交前一条命令可检查。
- 删除已存在的会话 ID 日志。

**Non-Goals:**

- 不改接口形状、契约版本、`FEATURE_*` 或数据表。
- 不接入 `acceptance.ps1`（SEC2 门禁属 W7）。
- 不向外部模型/ASR 供应商传播请求号。
- 不引入日志平台、采样或脱敏代理。

## Decisions

### 1. request_id 存 context，并写回请求头

`logging` 新增：

```go
func WithRequestID(ctx context.Context, id string) context.Context
func RequestID(ctx context.Context) string
```

中间件在生成/沿用后执行 `r = r.WithContext(WithRequestID(r.Context(), id))`，同时 `r.Header.Set("X-Request-Id", id)` 与响应头写入。`httpx.WriteError` 先读请求头，缺失时读 context。

### 2. 传播用显式辅助，只给站内客户端

`httpx.PropagateRequestID(ctx, req)`：从 context 取 id 写入请求头；为空则什么都不做。10 个站内客户端在 `NewRequestWithContext` 之后调用它。外部 LLM 与 ASR engine 的请求**不调用**，避免把关联标识发出去。

### 3. 检查脚本用键白名单 + 值禁区

`scripts/check-log-fields.ps1`：

- 扫描 `services/`、`packages/` 下 `.go` 文件的 `logger.<Level>(` 与 `slog.<Level>(` 调用；
- 解析调用参数的顶层逗号，第 1 个是消息，之后按"键, 值"成对处理；键必须是整段源码中的双引号字面量，且在白名单内；
- 值参数出现禁止标识符（`sessionID`、`session_id`、`body`、`content`、`transcript`、`audio`、`token`、`authorization`、`code` 等）时失败；
- 支持 `-Path <dir>` 以便用临时目录做自测；默认扫描仓库；
- 只读源码，不联网、不读 `.env.local`。

已知局限：不做完整 Go 语法分析，多行调用与非常规写法可能漏扫；脚本对漏扫不承诺，只对扫到的违规判失败。白名单维护在脚本顶部，新增键必须同提交更新。

### 4. 移除 tts 的会话 ID 日志

把 `"session", sessionID` 改为 `"request_id", logging.RequestID(r.Context())`。失败次数与"本场应转无声"保留；定位改由 request_id 串联。

### 5. 不升契约版本

没有请求/响应形状变化；request_id 原本就在错误体里，只是从空值变成真实值。这是修复而非契约变更。

## Risks / Trade-offs

- **扫描器漏报** → 用临时目录自测覆盖"未知键、会话 ID、正文、合法键"四类；门禁之外仍有代码评审。
- **白名单变成长名单** → 新键必须在同提交登记，评审时能看到用途。
- **漏改某个客户端** → 逐个文件核对 19 处调用，D6/D7 复跑兜底；外部方向明确不调用辅助。
- **错误体 request_id 仍空** → 中间件写回后 WriteError 直接读到；补单测断言。

## Migration Plan

无迁移。部署后日志与错误体开始带真实 request_id；回退是还原中间件、httpx、客户端与脚本。

## Open Questions

无。

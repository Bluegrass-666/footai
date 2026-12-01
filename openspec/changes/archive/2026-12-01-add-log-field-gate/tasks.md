# Tasks

## 1. request_id 基础

- [x] 1.1 `packages/gokit/logging` 新增 `WithRequestID(ctx, id)` 与 `RequestID(ctx)`；中间件生成或沿用后写回请求头、响应头与 context。验证：单测覆盖"无入站生成、有入站沿用、响应头与 context 一致"三种情况，`go test ./packages/gokit/logging/` 通过。
- [x] 1.2 `httpx.WriteError` 先读请求头、缺失时读 context；验证：单测断言错误体 `request_id` 非空且与请求/context 一致。

## 2. 站内传播

- [x] 2.1 `httpx.PropagateRequestID(ctx, req)`：从 context 取 id 写入请求头，空值不写。验证：单测覆盖有值/无值两种情况。
- [x] 2.2 在 10 个站内客户端文件、19 处 `NewRequestWithContext` 之后调用该辅助：companion（facts/gateway/recall/tts）、director/source、gateway/factsclient、realtime/gateway、tts/session。外部 LLM 与 ASR engine **不调用**。验证：全部服务构建通过；`scenario-recovery`、`run-evals` 等跨服务路径仍通过（由 D6/D7 兜底）。

## 3. 移除已有违规

- [x] 3.1 把 tts 合成失败日志中的 `"session", sessionID` 改为 `"request_id", logging.RequestID(r.Context())`；失败次数与"本场应转无声"保留。验证：该包测试通过，日志源码不再出现会话标识。

## 4. 自动断言

- [x] 4.1 新建 `scripts/check-log-fields.ps1`：扫描 `.go` 的 `logger.*` / `slog.*` 调用，键必须在脚本顶部白名单内，值不得出现会话 ID、正文、转写、音频、令牌等标识符；支持 `-Path` 方便自测。验证：临时目录中"未知键、会话 ID、正文"三类样本均退出 1，"合法键"样本退出 0。
- [x] 4.2 对仓库运行检查并修正所有命中项。验证：`pwsh scripts/check-log-fields.ps1` 退出 0；新增键已在白名单登记。

## 5. 集成验证与交接

- [x] 5.1 复跑 `acceptance.ps1 -Stage D6` 与 `-Stage D7`。验证：D6 6/6、D7 15/15。
- [x] 5.2 在 `docs/handover/add-log-field-gate.md` 记录：白名单位置与维护方式、值禁区清单、传播范围与外部例外、回退方法。验证：交接记录含上述四项。

## Workflow follow-up

- 按项目评审要求完成审阅后，`openspec archive add-log-field-gate` 同步主规格。
- 归档后确认 `openspec/specs/observability-fields` 已包含全部要求。

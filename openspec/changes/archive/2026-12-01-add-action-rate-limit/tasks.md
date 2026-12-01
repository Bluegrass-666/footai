# Tasks

## 1. 限流器

- [x] 1.1 新建 `packages/gokit/ratelimit`：固定窗口 `Allow(action, key string, limit int, window time.Duration) (bool, time.Duration)`，并发安全，返回窗口剩余时长。验证：`go test ./packages/gokit/ratelimit/` 覆盖允许、超限、窗口过期与不同键互不影响。

## 2. 网关接入

- [x] 2.1 `POST /v1/watch-sessions` 按进程常量键限制 120/分；超限返回 `429 too_many_requests` + `Retry-After`。验证：限流器单元测试覆盖 120 次边界；处理器只在建会话前多一行调用，`go test ./services/gateway/cmd/gateway/` 通过。
- [x] 2.2 `identity-requests` 10/小时/会话、`recovery/start` 10/小时/会话、`observations` 30/分/会话接入限流；429 映射与文案共用一处。验证：新增场景中身份第 11 次、恢复第 11 次、观察第 31 次都返回 429，且 `Retry-After` 存在。

## 3. 语音回合

- [x] 3.1 `services/voice` 的 `handleCreate` 在解码与 `operation_id` 校验之后、创建回合之前，按 `in.SessionID` 限制 10/分；超限 429。把判断抽成可单测的小函数。验证：该函数单元测试覆盖第 11 次被拒；语音场景仍通过，文字路径不受影响。

## 4. 契约与版本

- [x] 4.1 OpenAPI 为建会话、身份发起、恢复发起、观察、语音回合创建补 429；版本 `2.0.0 → 2.1.0`；同步 `buildinfo`、`check-contracts.ps1` 字面量、`packages/contracts/README.md`、`operations/runbooks/realtime.md`。验证：`check-contracts.ps1` 25/25，版本一致。

## 5. 集成验证与交接

- [x] 5.1 新增 `scripts/scenario-rate-limit.ps1`：身份发起第 11 次 429、恢复发起第 11 次 429、观察第 31 次 429、语音第 11 次 429（若语音依赖不可用则明确记"未验证"，不得记为通过）；同时断言结束、静音与环境在所有配额用尽后仍返回 200。验证：脚本全部通过。
- [x] 5.2 复跑 `acceptance.ps1 -Stage D6` 与 `-Stage D7`。验证：D6 6/6、D7 15/15。
- [x] 5.3 在 `docs/handover/add-action-rate-limit.md` 记录：阈值、豁免清单、进程内计数边界（重启清零、多实例放大）、回退方法。验证：交接记录含上述四项。

## Workflow follow-up

- 按项目评审要求完成审阅后，`openspec archive add-action-rate-limit` 同步主规格。
- 归档后确认 `openspec/specs/action-rate-limit` 已包含全部要求。

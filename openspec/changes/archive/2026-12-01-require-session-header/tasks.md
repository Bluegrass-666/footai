# Tasks

## 1. 网关控制端点绑定

- [x] 1.1 新增 `sessionBound` helper（缺头 400 `session_required`、头与路径不一致 404 `session_not_found`），六个处理器在解请求体与调用 store 之前使用；新增单元测试覆盖缺头、不一致、一致三种情况。验证：`go test ./services/gateway/cmd/gateway/` 通过。
- [x] 1.2 新增 `scripts/scenario-session-binding.ps1`：缺头 400、A 头 B 路径 404 且 B 状态不变、一致时控制版本加一、共享显示带正确头可结束。验证：脚本全部通过。

## 2. 隐私删除绑定

- [x] 2.1 删除处理器先查请求头（缺失 400），解码后比对请求体（不一致 404），在任何事务之前返回；访客仍可删除自己的本场。验证：绑定场景中删除三例通过；`scenario-deletion.ps1` 补头后仍 18/18。

## 3. 调用方更新

- [x] 3.1 Flutter `apps/companion_client/lib/main.dart` 六处会话调用补 `X-Watch-Session`：读取会话、控制、设备环境、暂停/恢复、结束、隐私删除。验证：`flutter analyze` 通过；无 Flutter 环境时在交接中记"未验证"，不得记为通过。
- [x] 3.2 评测 runner 的 `session.end`、`session.get`、`controls.update` 改用 `callWithHeader`。验证：`pwsh scripts/run-evals.ps1` 16/16。
- [x] 3.3 场景脚本逐处补头：用 `grep -n "/controls\|/end\|/environment\|/pause\|/resume\|watch-sessions/\$"` 列出调用点，逐个补 `X-Watch-Session`，不改断言。验证：`scenario-guest-session`、`scenario-idempotency`、`scenario-shared-display`、`scenario-rt3`、`scenario-pause-*` 全部通过。

## 4. 契约与版本

- [x] 4.1 OpenAPI 六个控制路径与 `POST /v1/privacy/deletions` 补 `SessionHeader` 与 `400` 响应；版本 `1.20.0 → 2.0.0`；同步 `buildinfo`、`check-contracts.ps1` 字面量、`packages/contracts/README.md` 版本记录、`operations/runbooks/realtime.md` 适用版本。验证：`pwsh scripts/check-contracts.ps1` 25/25，OpenAPI 与 `buildinfo` 版本一致。

## 5. 集成验证与交接

- [x] 5.1 复跑 `acceptance.ps1 -Stage D6` 与 `-Stage D7`。验证：D6 6/6、D7 15/15。
- [x] 5.2 在 `docs/handover/require-session-header.md` 记录：绑定口径（400/404）、调用方清单、2.0.0 的含义、回退方法。验证：交接记录含上述四项。

## Workflow follow-up

- 按项目评审要求完成审阅后，`openspec archive require-session-header` 同步主规格。
- 归档后确认 `openspec/specs/session-lifecycle` 与 `identity-profile` 已包含新要求。

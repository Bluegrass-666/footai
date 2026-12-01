# Proposal

## Why

身份确认码（6 位）与恢复码（8 位）目前都没有失败尝试限制：只要掌握挑战标识或主体标识，就可以在码的有效期内无限次提交。6 位码只有一百万种可能，单挑战无限重试让"一次性短码"实际退化为可穷举的口令。58 号施工设计已把这一项登记为差距 A（P0），本次先关掉它。

## What Changes

- 身份确认（`POST /v1/identity-confirmations/{id}`）：每个挑战最多允许 5 次失败；第 5 次失败即作废该挑战（`used_at` 置位），后续确认一律返回 `400 invalid_code`。
- 挑战作废后，同一会话 15 分钟内不能发起新的身份确认（`POST /v1/watch-sessions/{id}/identity-requests`），发起与确认均返回 `429 too_many_attempts`，并带 `Retry-After`。
- 恢复开始（`POST /v1/watch-sessions/{id}/recovery/start`）：同一会话连续 5 次失败后锁定 15 分钟，返回 `429 too_many_attempts`；成功恢复后清零。
- 新增持久化计数表 `app.auth_attempts`（迁移 `0026`）：只存范围、失败次数、窗口起点与锁定截止时间，**不存任何提交的码值**。
- 锁定期间用户仍保留访客本场、文字、控制、结束与退出；不追加身份确认、不使用角色化挽留文案、不新增资料收集。
- 契约：`packages/contracts/openapi/openapi.yaml` 为两个端点补 `429 too_many_attempts` 响应，契约版本按向后兼容升次版本；`packages/gokit/buildinfo` 同步。
- 不改删除、结束、共享显示与 `FEATURE_*` 默认值；不改恢复码一次性、10 分钟有效期与"确认前不预览"的既有语义。

**残留风险（写入设计并保留）**：会话创建尚未限流，恢复失败计数按会话时，攻击者可通过新开会话绕过 15 分钟冷却。该前提由 58 号 W3 的动作级限流补齐；本次不把限流夹带进来。

## Capabilities

### New Capabilities

无。尝试限制属于既有身份能力的安全要求，不单独立一个宽泛能力。

### Modified Capabilities

- `identity-profile`: 新增"身份确认 MUST 限制失败尝试并在作废后冷却"的要求与场景。
- `identity-recovery`: 新增"恢复开始 MUST 限制失败尝试并冷却"的要求与场景。

## Impact

- `services/gateway/internal/store/`：`identity.go`、`recovery.go` 增加计数与锁定判断；新增尝试计数读写（可复用同一 store）。
- `services/gateway/cmd/gateway/`：错误映射增加 `too_many_attempts`（429 + `Retry-After`），两个 handler 不变形。
- `infrastructure/database/migrations/0026_auth_attempts.sql`：新表与索引；按"扩展"阶段新增，不回填历史。
- `packages/contracts/openapi/openapi.yaml` 与 `packages/gokit/buildinfo`：错误响应与契约版本。
- `scripts/scenario-recovery.ps1` 或新增场景脚本：覆盖 5 次失败、作废、冷却、冷却后恢复；`SEC1` 后续接入（属 W7）。
- 不新增用户资料类别、不新增外部依赖、不联网；尝试计数属短生命周期状态，按保留等级 R0/R1 处理，过期行可清理。

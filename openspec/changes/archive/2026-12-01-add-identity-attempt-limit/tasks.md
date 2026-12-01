# Tasks

## 1. 数据层

- [x] 1.1 新增迁移 `infrastructure/database/migrations/0026_auth_attempts.sql`：给 `app.identity_challenges` 加 `attempts integer NOT NULL DEFAULT 0`；新建 `app.auth_attempts(session_id, kind, failures, locked_until, updated_at)`，`kind` 限定 `identity`/`recovery`，主键 `(session_id, kind)`，`session_id` 外键 `ON DELETE CASCADE`；登记 `schema_migrations`。验证：`pwsh scripts/check-migrations.ps1` 通过，迁移可正向执行。
- [x] 1.2 确认会话删除会级联清理计数：在 `scenario-deletion.ps1` 的既有路径上核对删除后 `auth_attempts` 无残留行。验证：同一脚本在改动后仍通过，且删除后查询计数为 0。

## 2. store 计数与锁定

- [x] 2.1 在 `services/gateway/internal/store` 新增计数读写：读取并锁定会话行、读取 `auth_attempts`、`ON CONFLICT DO UPDATE` 递增失败、设置/清除 `locked_until`、写路径清理一天前的残留行。验证：新增 store 测试覆盖递增、封顶、清零与清理分支。
- [x] 2.2 改造 `ConfirmIdentity`：锁顺序改为"先会话、后挑战"；先检查 identity 冷却（锁定则返回 `ErrTooManyAttempts`，不比较码值）；失败时递增挑战 `attempts`；第 5 次失败把挑战 `used_at` 置位并写入 15 分钟会话冷却；成功时清除冷却。验证：测试覆盖 4 次失败后正确码成功、第 5 次失败后正确码被拒、作废后 429。
- [x] 2.3 改造 `CreateIdentityChallenge`：在已持有的会话锁内检查 identity 冷却；锁定时返回 `ErrTooManyAttempts`，不删除旧挑战、不生成新码。验证：测试覆盖冷却期发起被拒与冷却期满可发起。
- [x] 2.4 改造 `StartRecovery`：同一事务内先检查 recovery 冷却；码无效时递增失败，达到 5 次写入 15 分钟锁定，本次仍返回 `400 invalid_recovery_code`；成功时删除计数行。验证：测试覆盖 5 次失败锁定、锁定期内正确码返回 429、成功清零。

## 3. HTTP 错误与契约

- [x] 3.1 新增 `ErrTooManyAttempts` 并在 `writeProfileError` 映射为 `429 too_many_attempts`；handler 按锁定截止时间设置 `Retry-After`；响应体只含 `code/message/request_id`，文案中性且说明本场仍可继续。验证：新增场景脚本断言状态码、`Retry-After` 存在、响应体无显示名/主体标识。
- [x] 3.2 更新 `packages/contracts/openapi/openapi.yaml`：三个端点补 `429 too_many_attempts` 响应；契约版本 `1.19.0 → 1.20.0`；同步 `packages/gokit/buildinfo/buildinfo.go`。验证：`pwsh scripts/check-contracts.ps1` 通过且版本一致。
- [x] 3.3 扩展 `scripts/scenario-recovery.ps1`（或新增 `scripts/scenario-identity-attempts.ps1`）：覆盖身份确认 5 次失败作废、冷却期发起返回 429、冷却后重新发起、恢复开始 5 次失败锁定、成功清零。验证：脚本在本机依赖下通过，失败时输出具体断言行。

## 4. 集成验证

- [x] 4.1 跑 `go build ./...` 与 `go test ./services/gateway/...`，确认既有身份、恢复、删除测试不回归。验证：命令退出 0；无 DSN 时明确标记未验证而不是通过。
- [x] 4.2 跑 `pwsh scripts/acceptance.ps1 -Stage D6`（恢复路径）与 `-Stage D7`（放行门），确认既有场景仍通过，报告记录未验证项。验证：报告生成且结论与既有行为一致。
- [x] 4.3 在 `docs/handover/` 记录本次试点的阈值、误伤观察入口与回退方法（不写真实用户内容）。验证：交接记录含"阈值 5 次 / 冷却 15 分钟 / 回退后锁定失效"三项。

## Workflow follow-up

- 按项目评审要求完成审阅后，`openspec archive add-identity-attempt-limit` 同步主规格。
- 归档后确认 `openspec/specs/identity-profile` 与 `identity-recovery` 已包含新要求。

# Design

## Context

See `proposal.md` - Why for motivation; `specs/identity-profile` 与 `specs/identity-recovery` 定义要求。这里只写实现约束。

- 身份确认：`store.CreateIdentityChallenge` 在会话行上加锁、删除该会话旧的未用挑战，插入 10 分钟有效的 6 位码（只存 SHA-256）；`store.ConfirmIdentity` 锁挑战行，校验未用、未过期、哈希一致，成功则原地升级主体。
- 恢复：`store.IssueRecoveryCode` 生成 8 位一次性码；`store.StartRecovery` 锁会话行、校验主体与码哈希、核销码后建 5 分钟挑战；`store.ConfirmRecovery` 只认挑战与会话绑定。
- HTTP 层：`writeProfileError` 统一映射错误码；现有 `invalid_code`、`invalid_recovery_code` 都是 `400`，错误体不含对象状态。
- 存储：迁移到 `0025`；会话有 6 小时绝对期限与 30 分钟空闲超时；Redis 只用于票据与广播，不是事实来源。
- 契约：`check-contracts.ps1` 校验 OpenAPI 与 `buildinfo.ContractVersion` 一致（现为 `1.19.0`）。

## Goals / Non-Goals

**Goals:**

- 让"一次性短码"在单会话内不可穷举：5 次失败后挑战作废、会话冷却 15 分钟。
- 计数持久、可测试、与会话同生命周期；不引入新依赖。
- 锁定期间的响应与普通失败一样中性，不泄露对象状态，不追加资料收集。
- 中止后用户仍可用访客本场、文字、控制与结束。

**Non-Goals:**

- 不做动作级限流与限流中间件（属 58 号 W3）。
- 不改删除端点认证、控制类端点会话绑定（属 W2-B/C）。
- 不改恢复码长度、有效期、一次性语义，也不改挑战有效期。
- 不引入 Redis 计数器、不引入新观测组件。

## Decisions

### 1. 计数落 Postgres，不用 Redis 或内存

新增迁移 `0026_auth_attempts.sql`：

```sql
ALTER TABLE app.identity_challenges
    ADD COLUMN IF NOT EXISTS attempts integer NOT NULL DEFAULT 0;

CREATE TABLE IF NOT EXISTS app.auth_attempts (
    session_id   text NOT NULL REFERENCES app.watch_sessions(session_id) ON DELETE CASCADE,
    kind         text NOT NULL CHECK (kind IN ('identity', 'recovery')),
    failures     integer NOT NULL DEFAULT 0,
    locked_until timestamptz NULL,
    updated_at   timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (session_id, kind)
);
```

- 挑战级次数放 `identity_challenges.attempts`：与挑战同生共死，作废后随挑战失效。
- 会话级冷却与恢复失败计数放 `auth_attempts`：与会话同生命周期，`ON DELETE CASCADE` 随会话删除。
- **不选 Redis**：Redis 是短生命周期缓存，驱逐或重启会重置安全计数；把账户保护建在可丢状态上，等于在故障时自动放宽。**不选进程内 map**：多实例不一致，且重启即清零。

过期行清理：写路径上顺手 `delete from app.auth_attempts where updated_at < now() - interval '1 day' and (locked_until is null or locked_until < now())`；不建异步任务（属 58 号差距 I，不在本次）。

### 2. 身份确认：挑战 5 次 + 会话冷却

- `ConfirmIdentity` 先锁会话行，再锁挑战行（统一"先会话后挑战"的锁顺序，避免与 `CreateIdentityChallenge` 死锁）。
- 下单事务内同时读该会话的 `auth_attempts(kind='identity')`：
  - `locked_until > now()` → 返回 `ErrTooManyAttempts`，**不比较码值**；
  - 否则比较哈希；不一致时 `attempts = attempts + 1`；
  - `attempts` 达到 5 时：把挑战 `used_at` 置位，并把会话冷却行 `locked_until = now() + 15 minutes`；
  - 成功时：删除该会话的 identity 冷却行。
- `CreateIdentityChallenge` 在已持有的会话锁内检查同一冷却行；锁定则返回 `ErrTooManyAttempts`，不删除旧挑战、不生成新码。
- 第 5 次失败本身仍返回 `400 invalid_code`（与普通错误一致）；之后的提交才返回 `429`。这样攻击者无法从第 5 次的响应判断是否触发了锁定。

### 3. 恢复开始：会话连续 5 次失败

- `StartRecovery` 已锁会话行；在同一事务内先查 `auth_attempts(kind='recovery')`，锁定时返回 `ErrTooManyAttempts`。
- 码无效：`failures + 1`；达到 5 时 `locked_until = now() + 15 minutes`，本次仍返回 `400 invalid_recovery_code`。
- 成功：删除该行（清零）。
- **为什么按会话而不按主体**：按主体计数会给攻击者一个"主体是否存在"的探测口（同一错误码在不同主体上表现不同），也会让任意人用随机主体 ID 灌表。按会话计数的代价是换会话可绕过，这一点如实写进风险，交由 W3 的动作级限流补齐。

### 4. 锁定响应与用户可见行为

- 新错误 `ErrTooManyAttempts` 映射为 `429 too_many_attempts`，响应体只有 `code/message/request_id`；handler 设置 `Retry-After`（按 `locked_until` 向上取整秒）。
- 文案中性："尝试次数过多，请稍后再试；本场仍可继续观看，也可以结束。" 不使用角色口吻，不追问，不索取更多资料。
- 冷却期间会话本身不受影响：快照、控制、仅文字、结束与退出照常。

### 5. 契约与版本

- `openapi.yaml` 在 `POST /v1/watch-sessions/{id}/identity-requests`、`POST /v1/identity-confirmations/{id}`、`POST /v1/watch-sessions/{id}/recovery/start` 增加 `429` 响应与 `too_many_attempts` 说明。
- 契约版本 `1.19.0 → 1.20.0`（向后兼容，新增错误分支），`packages/gokit/buildinfo` 同步；`check-contracts.ps1` 必须通过。

### 6. 日志与资料边界

- 只记录类别与结果（如 `identity_attempt_locked`），**不记录会话标识、挑战标识、提交的码值**；码本来也只存哈希。
- 不新增用户资料类别；计数表属于短生命周期安全状态（R0/R1），随会话级联删除。

## Risks / Trade-offs

- **换会话绕过恢复锁定** → 恢复码 8 位、10 分钟一次性，单会话 5 次已显著抬高成本；W3 的动作级限流补上会话创建这一前提。文档与提案都标注该残留风险。
- **误伤正常用户**（连续输错 5 次）→ 冷却 15 分钟且访客本场仍可用；阈值与文案在试点验证，不在本次加入自适应策略。
- **并发提交** → 统一锁顺序（先会话后挑战）加 `ON CONFLICT DO UPDATE`；`ConfirmIdentity` 的挑战行锁让同一挑战的尝试串行。
- **迁移回滚** → 代码回滚后新表与列保留但无人读取；锁定记录被忽略，属临时放宽，需在回滚说明中写明；不删除表，避免不可逆。
- **表增长** → `auth_attempts` 随会话删除级联清理，写路径再清一天前的残留；不在本次建异步任务。
- **契约版本漂移** → `check-contracts.ps1` 同时校验 OpenAPI 与 `buildinfo`，漂移即失败。

## Migration Plan

1. 扩展：执行 `0026`（加列 + 建表 + 索引），旧代码不受影响（`attempts` 默认 0）。
2. 部署：gateway 上线计数与锁定逻辑；无回填——历史挑战从 0 起算。
3. 验证：`go test ./services/gateway/...`；场景脚本覆盖 5 次失败、作废、冷却、冷却后重试、成功清零；`check-contracts.ps1`。
4. 回滚：先回滚 gateway 代码，保留迁移；锁定记录暂时失效。若需彻底回滚，另开迁移删除表与列，不在本次删除。

## Open Questions

无。阈值（5 次 / 15 分钟）与计数维度（身份按挑战 + 会话冷却，恢复按会话）已在开工前的三项选择中确认。

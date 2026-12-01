# W2-A 身份确认与恢复的失败尝试限制

- 日期：2026-12-01
- 分支：`spec/security-drills`
- 变更：`openspec/changes/add-identity-attempt-limit/`（W2-A，58 号施工设计差距 A）

## 执行日期与系统

2026-12-01，Windows 11（本机开发环境）。工具版本以 `docs/handover/environment-baseline.txt` 为准。

## 工作区状态

- 迁移 `0026_auth_attempts.sql` 已应用（`applied=1 skipped=25`）；
- 新增 `app.auth_attempts` 与 `identity_challenges.attempts`；
- 未改任何 `FEATURE_*` 默认值；未接身份提供方。

## 阈值（用户可见行为）

- 身份确认：每个挑战最多 5 次失败；第 5 次失败即作废挑战；
- 作废后同一会话 15 分钟内不能发起或提交确认，返回 `429 too_many_attempts` + `Retry-After`；
- 恢复开始：同一会话连续 5 次失败后锁定 15 分钟；恢复码与身份确认同阈值同冷却；
- 锁定期间仍可用访客本场、文字、控制与结束。

## 误伤观察入口

- 日志事件 `auth_attempt_locked`，只含 `kind`（identity/recovery），不含会话、挑战或码值；
- 只读查询：`select kind, count(*) from app.auth_attempts where locked_until > now() group by kind;`
- 复演：`pwsh scripts/scenario-identity-attempts.ps1`；
- 用户端：429 文案说明"本场仍可继续观看，也可以结束"。

## 回退方法

1. 回滚 gateway 代码，保留迁移 `0026`；`auth_attempts` 与 `attempts` 列无人读取，锁定暂时失效；
2. 需要立即解锁单会话时：
   `update app.auth_attempts set locked_until = now() - interval '1 second' where session_id = '<id>';`
3. 彻底回滚（删表与列）需另开迁移，本次不做，避免不可逆。

## 验证记录

| 检查 | 结果 |
|---|---|
| `check-migrations.ps1` | 通过（26 文件） |
| 全部服务构建 | 通过 |
| `go test ./services/gateway/...`（含 DSN） | 通过 |
| `scenario-identity-attempts.ps1` | 16/16 |
| `scenario-deletion.ps1`（含级联核对） | 18/18 |
| `acceptance.ps1 -Stage D6` | 6/6 通过 |
| `acceptance.ps1 -Stage D7` | 15 通过 / 0 失败，结论：通过（待两单修复一并生效后） |
| `check-contracts.ps1` | 25/25，契约 1.20.0 |

## 已知阻塞与不确定

1. **D7 曾阻断**：观测/事实两个场景（`demo-001` 已 `confirmed`）与 `CTRL-TEXT-001`（默认语音能力为 `local`）在基线上复现，已分别由 `fix-demo-fixture-reset` 与 `fix-ctrl-text-voice-precondition` 修复；三单合并后 D7 为 15/15。
2. **换会话绕过**：恢复失败按会话计数；会话创建尚未限流，攻击者可换会话重试。由 58 号 W3 的动作级限流补齐，本次不夹带。
3. **阈值未在真实用户上验证**：5 次 / 15 分钟是首轮假设，误伤率需在试点观察。

## 下一步

- W2-B/C（删除端点归属证明、控制类端点会话绑定）；
- W3 动作级限流。

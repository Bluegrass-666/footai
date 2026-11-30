# 运营导播台运行手册：名册、授权与模式切换

> 适用：`services/facts` 的本机运营面（54 号）。只用于演练与受控试点；真实人员、真实赛事来源尚未接入。

## 1. 名册从哪里来

- 仓库只提交示例：`infrastructure/operator/operator-roster.example.json`。
- 真实名册放在 `infrastructure/operator/operator-roster.json`，已在 `.gitignore` 中，**不得入库**。
- 名册只保存 token 的 SHA-256，不保存明文；服务端只做常量时间比较。

```powershell
Copy-Item infrastructure/operator/operator-roster.example.json infrastructure/operator/operator-roster.json
```

## 2. 发放一个操作者

1. 为其分配一个一次性明文 token（不要与其他人共用）。
2. 计算哈希：

```powershell
$token = 'replace-with-a-new-random-token'
[Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData(
    [System.Text.Encoding]::UTF8.GetBytes($token))).ToLowerInvariant()
```

3. 在名册中加入条目：`operator_id`、`roles`（只从 `match_lead` / `fact_editor` / `publish_reviewer` 中选）、`match_scope`（内部场次 ID，不是外部 ID）、`valid_until`（RFC3339）、`token_sha256`。
4. 把明文 token 交给本人；不要写入仓库、文档、日志或聊天记录。

## 3. 启动与模式切换

```powershell
$env:APP_ENV = 'local'
$env:OPERATOR_ROSTER_FILE = 'infrastructure/operator/operator-roster.json'
# 其余环境变量（POSTGRES_DSN 等）按 .env.local 或既有方式提供
```

- **未设置** `OPERATOR_ROSTER_FILE`：fixture 模式。47 的自动确认与 `X-Admin-Token` 保持原样，运营入口返回 404。
- **设置且合法**：运营模式。候选只能经草稿与复核确认，自动确认关闭，`X-Admin-Token` 在管理端点失效。
- **设置但非法**（文件缺失、JSON 错误、未知角色、空名册、时间格式错误）：服务拒绝启动，退出码 2。

切换模式需要重启 facts 进程；同一进程内两种模式不会混用。

## 4. 失效与回退

| 场景 | 动作 | 生效时点 |
|---|---|---|
| 单次授权到期 | 确认 `valid_until` 已过 | 请求时立即拒绝（403 `expired`） |
| 人员离岗 | 从名册删除该条目并重启 | 重启后 |
| 紧急收缩 | 移除 `OPERATOR_ROSTER_FILE` 并重启 | 回到 fixture 模式，运营入口 404 |
| 名册损坏 | 服务拒绝启动；修复文件后重启 | 启动时 |

回退不会删除已发布事实；已发布事实仍由账本与快照承担，不需要反向迁移。

## 5. 现场检查

```powershell
# 运营入口是否可用（未配置名册时应为 404）
$env:OPERATOR_TOKEN = '<该操作者的 token>'
pwsh scripts/operator-match.ps1 -Match <内部场次ID> -State running -ExpectedVersion 0

# 审计（OC5 起提供）
docker compose --env-file .env.local -f infrastructure/compose/compose.yaml exec -T postgres `
  psql -U app -d football_companion -c "select action, operator_id, result, created_at from app.operator_audit order by created_at desc limit 20;"
```

## 6. 幂等与重试

- 每个变更操作都要带 `Idempotency-Key`；键由操作端生成，并在重试时**原样复用**。
- 同键同内容在 7 天内返回首次响应，带 `Idempotent-Replay: true`；不会再次影响用户端。
- 同键不同内容返回 `409 idempotency_conflict`，应换新键重新发起，而不是改写旧键的含义。
- 超过 7 天后同键视为新请求；旧的演练记录由 `operator-retention.ps1` 清理。
- 即使绕过键表（例如换了一个键），服务端仍会以草稿修订号、账本 `operation_id` 与状态机拒绝第二次效果。

## 7. 安全暂停

```powershell
# 立即暂停某场的自动声音与动作（可先不写理由）
$env:OPERATOR_TOKEN = '<safety_observer 的 token>'
pwsh scripts/operator-pause.ps1 -Scope match -Match <内部场次ID> -Targets voice,action -ReasonCategory safety

# 全局暂停（需要名册里的 match_scope 含 *）
pwsh scripts/operator-pause.ps1 -Scope global -Targets voice -ReasonCategory safety

# 30 分钟内补理由；理由补齐前不能确认恢复
# 恢复：发起与确认必须是两个人
pwsh scripts/operator-resume.ps1 -PauseID <pause_id> -Action request
$env:OPERATOR_TOKEN = '<publish_reviewer 的 token>'
pwsh scripts/operator-resume.ps1 -PauseID <pause_id> -Action confirm
```

- 暂停不会自动解除；30 分钟未补理由会保持暂停并标记为待处理。
- 暂停不阻断事实发布、更正、撤回，也不阻断用户主动发起的文字。
- 用户已选择安静、仅文字、结束或删除时，解除暂停也不会恢复那些能力。

## 8. 禁止事项

- 不共享 token，不用一个 token 同时扮演编辑与复核。
- 不把真实人员姓名、联系方式写入名册或审计。
- 不为了"先跑起来"把 `valid_until` 设成很远的将来而不留复核日期。

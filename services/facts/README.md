# facts — 比赛事实、来源、确认与更正

## 目的

维护可版本化、可更正、可解释的公共比赛事实账本，并对外提供当前已确认快照与"正在确认"状态。

**不解决**：角色怎么表达、用户怎么看到、用户资料怎么管理。它只回答"这场比赛现在能确认到什么程度"。

## 合同

- **输入**：来源候选（fixture 或受限来源）、运营草稿、复核决定、更正与撤回指令。
- **输出**：账本条目（`fact_ledger_entries`）、快照版本（`match_snapshots`）、`fact.*` 事件。
- **状态**：候选 → 草稿 → 待复核 → 已发布；更正与撤回追加条目并关联目标，不改写旧条目。
- **版本**：快照版本单调递增；旧版可追溯但不可再被引用。
- **失败结果**：来源冲突未解时**禁止结论性投影**，只输出候选与"正在核对"；来源不可达时保留上次确认快照与等待说明。
- **运营模式**：设置 `OPERATOR_ROSTER_FILE` 后进入运营模式——候选只能经草稿与独立复核确认，自动确认关闭，旧 `X-Admin-Token` 失效；未设置时保持 fixture 行为。
- **运营契约**：`/v1/admin/operator/*` 仅 `APP_ENV=local` 注册，逐人 `X-Operator-Token`，变更型请求必须带 `Idempotency-Key`；错误码见 OpenAPI 1.18.0。
- **安全暂停**：声音 / 动作 / 主动表达三项独立开关，可按场次或全局生效；理由须在 30 分钟内补录；恢复由 `safety_observer` 发起、另一名 `publish_reviewer` 确认。暂停不阻断事实发布与文字回合。

**不做什么**：不接收用户观察作为输入；不存用户"我看到了进球"的原文；不做预测比分或角色式解读；不展示用户资料。

## 场景验收

| 情境 | 期望 |
|---|---|
| 正常 | 复核发布后写入新账本条目与快照，下游可读取 |
| 待确认 | 草稿与等待不改变快照、不发事件；任何呈现层不得出现确定语气 |
| 冲突 | 两个来源矛盾 → 冲突簇成立，发布被拒并保持保守 |
| 更正 | 旧条目失效，旧快照不可再被引用，出站意图取消 |
| 撤回 | 该事实移出可用集合，衍生表达同步停止 |
| 乱序 | 迟到消息按版本与幂等键判定陈旧，不得覆盖较新结论 |
| 越权 | 角色、场次范围或有效期不符时拒绝，且无业务副作用 |
| 用户观察混入 | 写入被拒绝并记录为缺陷 |

## 运行入口

```powershell
# fixture 模式（不配置名册，47 行为）
pwsh scripts/dev-up.ps1
pwsh scripts/run-service.ps1 facts          # 默认 127.0.0.1:8081

# 运营模式：复制示例名册后启动
Copy-Item infrastructure/operator/operator-roster.example.json infrastructure/operator/operator-roster.json
$env:OPERATOR_ROSTER_FILE = 'infrastructure/operator/operator-roster.json'
pwsh scripts/operator-match.ps1 -Match demo-match-001 -State running

go test ./services/facts/...
pwsh scripts/acceptance.ps1 -Stage OC1
```

健康端点：`GET /healthz`、`GET /readyz`、`GET /version`。依赖：PostgreSQL。

运营入口：`/v1/admin/operator/match-state`、`/drafts`、`/drafts/{id}/submit`、`/drafts/{id}/decisions`、`/facts/{entry_id}/corrections`、`/facts/{entry_id}/retractions`、`/audit`、`/safety-pauses`（含 reasons、release-requests、release-confirmations）。

安全暂停的公开读取：`GET /v1/matches/{id}/safety`，只返回三个开关与 `safety_version`。

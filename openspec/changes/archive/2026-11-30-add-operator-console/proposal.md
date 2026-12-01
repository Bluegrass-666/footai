# Proposal

## Why

当前事实管理面只有一个 `X-Admin-Token`，`actor` 固定为 `admin`；候选经 `apply-candidate.ps1` 在无冲突时自动确认。系统无法证明"一条公共事实不是由单人直接发布的"，也没有在比赛压力下"先等待、再复核、错误可收回"的操作路径。这正是 54 号《企业导播台、权限和操作幂等》要求补齐的部分。

## What Changes

- 新增运营名册 `OPERATOR_ROSTER_FILE`：逐人 token、三个角色（`match_lead` / `fact_editor` / `publish_reviewer`）、场次范围与有效期；名册存在即进入运营模式。
- 新增场次运营状态（准备中 / 运行中 / 收束中 / 已关闭）与操作入口；收束后阻断新建事实，只允许更正、撤回与放弃草稿。
- 新增草稿与复核链：草稿 MUST 引用已存在的账本候选条目；发布 MUST 同时满足五条门槛，且复核人 ≠ 草稿创建人；草稿、复核、等待 MUST NOT 产生任何公共事件。
- **BREAKING**（仅本机管理面）：名册存在时，47 的自动确认关闭，旧 `X-Admin-Token` 在 `fact-conflicts` / `eligibility` 端点失效；未配置名册时保留 47 的 fixture 行为。
- 新增 `Idempotency-Key` 首次响应记录与效果侧唯一约束；重复、迟到请求 MUST NOT 产生第二次用户可见副作用，响应区分已执行 / 已重复 / 已拒绝 / 需要复核。
- 新增更正、撤回的运营入口与最小审计线索（R4，90 天）；审计 MUST NOT 提供跨人聚合或用户资料。
- OpenAPI 1.16.0 → 1.17.0，新增 `/v1/admin/operator/*` 七条路径，仅 `APP_ENV=local` 注册。
- 用户端 MUST NOT 改动：快照与 `fact.*` 事件语义沿用 47，用户只看见结果。

## Capabilities

### New Capabilities

- `operator-console`: 运营名册与逐操作鉴权、场次运营状态、草稿/复核/发布链、运营模式开关、操作幂等、最小审计与保留。

### Modified Capabilities

- `fact-ledger`: 自动确认的适用条件改变——仅在未配置运营名册时允许；运营模式下候选 MUST 经草稿与独立复核才能确认。
- `fact-conflict`: 裁决端点的鉴权改变——名册存在时 MUST 使用运营 token 与 `publish_reviewer` 角色，旧 `X-Admin-Token` MUST 失效。

## Impact

- `services/facts`：新增运营鉴权中间件、`operator` 路由与存储；`ingest` 自动确认路径增加模式判断。
- `infrastructure/database/migrations/0023_operator_console.sql`：四张运营表 + 一条账本唯一索引。
- `packages/contracts/openapi/openapi.yaml` 升 1.17.0；错误码与路径断言进入 `check-contracts.ps1`。
- `scripts/`：`operator-*.ps1` 操作端、`scenario-ops-*` / `scenario-*` 场景、`operator-retention.ps1`。
- 47 的既有场景脚本在未配置名册时必须保持通过；OC2 起需要新增"名册模式"回归。
- `CONTEXT.md` 已补充「运营与导播」术语；本变更不新增用户端代码或文案。

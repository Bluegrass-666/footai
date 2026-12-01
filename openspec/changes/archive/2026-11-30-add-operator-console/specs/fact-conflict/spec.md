# Spec Delta

## MODIFIED Requirements

### Requirement: 裁决 MUST 受本地权限与幂等约束

裁决端点 MUST 仅在 `APP_ENV=local` 注册。未配置运营名册时 MUST 要求 `X-Admin-Token` 与 `LEDGER_ADMIN_TOKEN` 一致；配置运营名册时 MUST 改用运营 token，且操作者 MUST 具备 `publish_reviewer` 角色，`X-Admin-Token` MUST 失效；不满足时 MUST 返回 404。每个裁决 MUST 带幂等键并追加 `decision` 条目与最小审计。

#### Scenario: 无权限

- **WHEN** 非 local 环境或错误 token 调用裁决
- **THEN** 返回 404，不产生条目

#### Scenario: 并发裁决

- **WHEN** 两个裁决同时提交
- **THEN** 只有一个生效，另一个收到 409，用户端只有一个连续状态

#### Scenario: 名册模式下旧令牌失效

- **WHEN** 已配置运营名册，请求只携带 `X-Admin-Token`
- **THEN** 返回 404，不产生裁决条目

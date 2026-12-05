# Spec Delta

## MODIFIED Requirements

### Requirement: 判定端点 MUST 仅在本机开发环境存在

所有 `/v1/admin/*` 端点 MUST 只在显式开关开启且当前环境受控时注册；开关未设置或为
`false`、环境不受控时 MUST NOT 注册，请求 MUST 一律返回 `404`，不得暴露该端点存在。

判定端点 `POST /v1/admin/eligibility/evaluate` MUST 仍然只在 `APP_ENV=local` 时注册，
且 MUST 校验 `X-Admin-Token`；其它环境或不带令牌 MUST 一律返回 `404`。

回放入口 `POST /v1/admin/replays` SHALL 由独立开关 `REPLAY_ADMIN_ENABLED` 控制（默认关闭）；
注册后 MUST 校验 `X-Admin-Token`，令牌缺失或错误时 MUST 返回 `401`，且 MUST NOT 启动回放。

新增路径 MUST 以向后兼容的方式升次版本：本次 `info.version` 从 `2.15.0` 升到 `2.16.0`，
服务 `/version` MUST 返回同一 `contract_version`。

#### Scenario: 非本机环境

- **WHEN** 以 `APP_ENV=staging` 启动并请求该路径
- **THEN** 返回 404，路由未注册

#### Scenario: 缺少管理令牌

- **WHEN** 本机环境下不带 `X-Admin-Token` 请求
- **THEN** 返回 404，不返回任何判定

#### Scenario: 回放入口开关关闭

- **WHEN** `REPLAY_ADMIN_ENABLED` 为 `false`
- **THEN** `POST /v1/admin/replays` 返回 404

#### Scenario: 回放入口令牌错误

- **WHEN** 开关为真，请求携带错误的 `X-Admin-Token`
- **THEN** 返回 401
- **AND** 不启动任何回放

#### Scenario: 契约版本一致

- **WHEN** 服务启动并响应 `/version`
- **THEN** 返回的 `contract_version` 为 `2.16.0`

## ADDED Requirements

### Requirement: 房间回放入口 MUST 以会话绑定且不在客户端暴露管理令牌

客户端启动回放 MUST 只调用会话级入口 `POST /v1/watch-sessions/{id}/replay`。该入口 MUST
要求 `X-Watch-Session`，且请求头中的会话 MUST 与路径中的本场一致；不一致时 MUST 返回
`400 session_required` 且不产生副作用。公开的 Web 产物中 MUST NOT 出现管理令牌。
受控开关关闭时该入口 MUST NOT 注册，请求返回 `404`。

#### Scenario: 会话头缺失

- **WHEN** 调用房间回放入口时不带 `X-Watch-Session`
- **THEN** 返回 `400 session_required`
- **AND** 不启动回放

#### Scenario: 开关关闭

- **WHEN** 受控开关为 `false`
- **THEN** 会话级回放入口返回 `404`

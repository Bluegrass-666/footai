# Spec Delta

## ADDED Requirements

### Requirement: 判定端点 MUST 仅在本机开发环境存在

`POST /v1/admin/eligibility/evaluate` MUST 只在 `APP_ENV=local` 时注册，且 MUST 校验 `X-Admin-Token`；其它环境或不带令牌 MUST 一律返回 404，不得暴露该端点存在。

#### Scenario: 非本机环境

- **WHEN** 以 `APP_ENV=staging` 启动并请求该路径
- **THEN** 返回 404，路由未注册

#### Scenario: 缺少管理令牌

- **WHEN** 本机环境下不带 `X-Admin-Token` 请求
- **THEN** 返回 404，不返回任何判定

### Requirement: 判定 MUST 先落记录再返回

判定端点 MUST 先把结果写入不可变记录，再返回给调用方；写入失败时 MUST 返回 503 且 MUST NOT 返回判定结果，避免出现"看起来成功但没有证据"的判定。

#### Scenario: 记录写入失败

- **WHEN** 记录表不可写
- **THEN** 返回 503 `decision_not_recorded`，响应体不含 `decision`

### Requirement: 控制面 MUST 声明防剧透档位字段

`PATCH /v1/watch-sessions/{id}/controls` 的请求体 MUST 接受可选字段 `spoiler_mode`，合法值只能是 `strict`、`balanced`、`fast`；缺省时 MUST 不改变现有行为。响应 MUST 回显生效档位与新的控制版本。

#### Scenario: 合法档位

- **WHEN** 提交 `{"spoiler_mode":"strict","expected_version":3}`
- **THEN** 返回 200，档位为 `strict`，控制版本为 4

#### Scenario: 未携带档位

- **WHEN** 请求只包含 `quiet` 或 `text_only`
- **THEN** 行为与本变更前一致，档位保持不变

#### Scenario: 非法档位

- **WHEN** 提交 `{"spoiler_mode":"turbo","expected_version":3}`
- **THEN** 返回 400，档位与控制版本都不变

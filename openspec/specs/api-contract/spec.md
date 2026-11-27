# api-contract Specification

## Purpose

定义服务对外承诺的契约版本、请求头、幂等与版本冲突规则，以及错误如何按用户影响分类，使客户端与后续能力可以依赖稳定的接口语义。

## Requirements

### Requirement: 契约版本 MUST 显式声明且与运行时一致

契约文件 MUST 声明 `info.version`；服务 `/version` MUST 返回同一 `contract_version`。新增路径 MUST 以向后兼容的方式升次版本，破坏性变更 MUST 升主版本。

#### Scenario: 版本一致

- **WHEN** 查询 `/version`
- **THEN** 返回的 `contract_version` 与 OpenAPI `info.version` 相同

#### Scenario: 契约缺失关键内容

- **WHEN** 契约缺少业务路径、请求头、错误码或版本声明
- **THEN** 契约检查失败并指出缺项

### Requirement: 私人资料与写操作 MUST 声明必要请求头

私人资料接口 MUST 要求 `X-Watch-Session`；高影响写操作 MUST 要求 `Idempotency-Key`。缺失时 MUST 返回 `400`，不得执行副作用。

#### Scenario: 缺少会话上下文

- **WHEN** 请求私人资料但没有 `X-Watch-Session`
- **THEN** 返回 `400 session_required`

#### Scenario: 缺少幂等键

- **WHEN** 保存或删除资料但没有 `Idempotency-Key`
- **THEN** 返回 `400 idempotency_key_required`，不写入

### Requirement: 幂等键 SHALL 返回首次结果

同键同请求 MUST 返回首次的状态码与响应体；同键不同请求 MUST 返回 `409 idempotency_conflict`，不执行第二次副作用。

#### Scenario: 重复保存

- **WHEN** 用相同键与相同请求体重复保存
- **THEN** 返回同一对象 id 与首次状态码，存储中只有一条记录

#### Scenario: 键复用异体

- **WHEN** 相同键携带不同请求体
- **THEN** 返回 `409`，原记录不变

### Requirement: 版本与状态冲突 MUST 按优先级拒绝

控制与资料写入 MUST 校验版本；旧版本 MUST 被拒且不覆盖新值。会话已结束或已到期时 MUST 优先返回 `409 session_ended`，而不是版本冲突。

#### Scenario: 陈旧版本

- **WHEN** `expected_version` 低于当前版本
- **THEN** 返回 `409 version_conflict`，当前值不变

#### Scenario: 结束优先

- **WHEN** 会话已结束后提交控制
- **THEN** 返回 `409 session_ended`，与版本是否匹配无关

### Requirement: 错误 MUST 按用户影响分类且不泄露内部信息

错误响应 MUST 包含 `code`、中性 `message` 与 `request_id`，MUST NOT 包含堆栈、内部地址或角色化挽留文案。

#### Scenario: 依赖失败

- **WHEN** 数据库不可达
- **THEN** 返回 `503 dependency_unavailable`，说明可重试，不暴露连接串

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

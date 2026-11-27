# Spec Delta

## Purpose

定义服务对外承诺的契约版本、请求头、幂等与版本冲突规则，以及错误如何按用户影响分类，使客户端与后续能力可以依赖稳定的接口语义。

## ADDED Requirements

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

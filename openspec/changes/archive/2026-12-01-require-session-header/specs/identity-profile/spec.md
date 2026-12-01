# Spec Delta

## ADDED Requirements

### Requirement: 整场删除 MUST 由持有该会话凭据的请求发起

`POST /v1/privacy/deletions` MUST 携带 `X-Watch-Session`，且 MUST 与请求体 `session_id` 一致。缺失 MUST 返回 `400 session_required`；不一致 MUST 返回 `404 session_not_found`，且 MUST NOT 建立墓碑。访客 MUST 仍可删除自己的本场；凭据 MUST NOT 写入日志。

#### Scenario: 访客删除自己的本场

- **WHEN** 访客会话的请求头与请求体指向同一会话
- **THEN** 返回 200，先立墓碑再清理

#### Scenario: 缺失凭据

- **WHEN** 请求体带会话 ID 但不带请求头
- **THEN** 返回 `400 session_required`，不建立墓碑

#### Scenario: 头与体不一致

- **WHEN** 请求头是会话 A、请求体是会话 B
- **THEN** 返回 `404 session_not_found`，B 不建立墓碑、不被删除

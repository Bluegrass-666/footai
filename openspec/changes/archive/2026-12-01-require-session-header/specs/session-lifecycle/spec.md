# Spec Delta

## ADDED Requirements

### Requirement: 会话控制端点 MUST 绑定会话凭据

结束、暂停、恢复、控制、设备环境与读取会话的请求 MUST 携带 `X-Watch-Session`，且 MUST 与路径中的会话标识一致。缺失 MUST 返回 `400 session_required`；不一致 MUST 返回 `404 session_not_found` 并 MUST NOT 执行写入。共享显示 MUST NOT 因此被拒：用户仍可结束、静音与切回个人显示。校验 MUST NOT 延迟已表达的结束或静音。

#### Scenario: 缺失凭据

- **WHEN** 不带 `X-Watch-Session` 请求 `PATCH /v1/watch-sessions/{id}/controls`
- **THEN** 返回 `400 session_required`，控制版本不变

#### Scenario: 头与路径不一致

- **WHEN** 请求头是会话 A、路径是会话 B
- **THEN** 返回 `404 session_not_found`，B 的状态与控制版本不变

#### Scenario: 一致才生效

- **WHEN** 请求头与路径都是同一会话并提交静音
- **THEN** 返回 200，控制版本加一

#### Scenario: 共享显示仍可控

- **WHEN** 共享显示的会话带正确凭据请求结束
- **THEN** 返回 200，结束仍然优先

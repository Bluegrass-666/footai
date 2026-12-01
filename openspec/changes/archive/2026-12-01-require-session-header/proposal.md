# Proposal

## Why

私人资料端点已经要求 `X-Watch-Session`，但结束、暂停、恢复、控制、设备环境、读取会话，以及 `POST /v1/privacy/deletions`，都只认路径或请求体里的会话 ID。同一条凭据在不同端点上有两种用法：一处要求带头，一处给路径就行。将来把会话 ID 换成真实令牌时，这些端点会绕过新的凭据通道；客户端拿错会话 ID 时也不会被服务端拦下。

## What Changes

- 网关的六个控制类端点 MUST 要求 `X-Watch-Session`，且与路径中的会话标识一致：
  `POST /end`、`POST /pause`、`POST /resume`、`PATCH /controls`、`PATCH /environment`、`GET /watch-sessions/{id}`。
  - 缺失头 → `400 session_required`，不执行任何写入；
  - 头与路径不一致 → `404 session_not_found`，不透露另一个会话是否存在；
  - 共享显示不因此被拒（用户仍要能结束、静音、切回个人显示）。
- `POST /v1/privacy/deletions` MUST 要求 `X-Watch-Session` 且与请求体 `session_id` 一致：
  缺失 → `400 session_required`；不一致 → `404 session_not_found`，且 MUST NOT 建立墓碑。
  访客仍可删除自己的本场（不要求已验证身份）。
- 同步更新所有仓库内调用方：Flutter 客户端、评测 runner、场景脚本。
- OpenAPI 为这些端点补请求头与 `400` 响应；因"既有调用不带该头会被拒绝"，契约按破坏性变更升 **2.0.0**。
- 不改删除语义、不改 `FEATURE_*` 默认值、不改数据表。

## Capabilities

### New Capabilities

无。

### Modified Capabilities

- `session-lifecycle`: 新增"会话控制端点 MUST 绑定会话凭据"的要求。
- `identity-profile`: 新增"整场删除 MUST 由持有该会话凭据的请求发起"的要求。

## Impact

- `services/gateway/cmd/gateway/`：六个路由加绑定校验（共享一个 helper）。
- `services/privacy/cmd/privacy/`：删除请求加头与体一致性校验。
- `apps/companion_client/lib/main.dart`：六处会话调用补请求头。
- `packages/evaluation/runner/main.go`：`session.end` / `session.get` / `controls.update` 改用带头的调用。
- `scripts/*.ps1`：调用控制类端点的场景补请求头（约 14 个脚本）。
- `packages/contracts/openapi/openapi.yaml`、`packages/gokit/buildinfo`、`scripts/check-contracts.ps1`、`packages/contracts/README.md`、`operations/runbooks/realtime.md`：契约 2.0.0。
- 无数据库迁移；无新增用户资料类别。

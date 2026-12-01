# Design

## Context

- 网关当前注册的控制类路由都不读 `X-Watch-Session`：`POST /end`、`POST /pause`、`POST /resume`、`PATCH /controls`、`PATCH /environment`、`GET /watch-sessions/{id}`。
- 私人资料端点已有 `personalContext`：缺头 `400 session_required`、共享显示 `403 unauthorized_scope`、已删除 `410 session_deleted`；恢复开始用 `404 session_not_found` 处理路径与头不一致。
- 隐私服务的删除处理器只读请求体 `session_id`，不读请求头。
- Flutter 客户端、评测 runner（`session.end` / `session.get` / `controls.update`）与约 14 个场景脚本都按"只给路径/体"调用。
- OpenAPI 这些路径只声明了 `SessionPath`；契约规则是"破坏性变更升主版本"，当前 `1.20.0`。

## Goals / Non-Goals

**Goals:**

- 同一条会话凭据在所有会话级端点上只有一种用法：`X-Watch-Session` 且与路径/体一致。
- 缺失与不一致都在执行任何写入之前被拒绝，且不泄露另一个会话是否存在。
- 仓库内所有调用方同步更新，D6/D7 仍全绿。

**Non-Goals:**

- 不引入真实身份提供方或令牌轮换。
- 不改变删除先生效、结束优先、共享显示可用等既有语义。
- 不在本变更里做动作级限流（W3）。

## Decisions

### 1. 每个路由显式调用一个共享 helper，不用全局中间件

中间件需要知道"哪些路径带 `{id}`、`POST /watch-sessions` 要排除、错误体怎么写"，反而把路由语义复制一份。helper 只做两件事：

```go
// 返回路径中的会话 ID；未通过时已写好错误响应。
func sessionBound(w http.ResponseWriter, r *http.Request) (string, bool) {
    id := r.PathValue("id")
    got := strings.TrimSpace(r.Header.Get(headerSession))
    if got == "" {
        httpx.WriteError(w, r, http.StatusBadRequest, "session_required",
            "需要本场会话标识才能操作")
        return "", false
    }
    if got != id {
        httpx.WriteError(w, r, http.StatusNotFound, "session_not_found",
            "没有找到这个本场会话")
        return "", false
    }
    return id, true
}
```

六个处理器在解请求体或调用 store 之前调用它。

### 2. 不一致返回 404，不返回 403

403 意味着"对象存在但你无权"，会变成"这个会话是否存在"的探测口。404 与既有恢复路径一致。

### 3. 共享显示不因此被拒

`personalContext` 拒绝共享显示是为了不暴露私人资料；控制与结束是用户主权，必须在大屏上也可用。绑定 helper 只校验凭据，不做显示方式判断，环境端点因此仍可切回个人显示。

### 4. 删除端点：先查头，再比体

缺失头时不读请求体，直接 `400 session_required`；解码后若 `session_id` 与头不一致，返回 `404 session_not_found`，且在任何事务之前返回，不建立墓碑。访客仍可删除（不要求已验证身份，红线 7 不变）。

### 5. 调用方在同一变更内更新

Flutter（六处）、评测 runner（`callWithHeader`）与场景脚本一起改。契约按破坏性变更升 `2.0.0`，同步 `buildinfo`、`check-contracts.ps1` 的字面量、`packages/contracts/README.md` 版本记录与 `operations/runbooks/realtime.md` 的适用版本。

备选：保留"路径即凭据"并写决策记录——被否，因为后续接入真实令牌时这些端点会绕过凭据通道，且现状已经一半要求头、一半不要求。

### 6. 脚本只加头，不改断言

场景脚本逐个补 `X-Watch-Session`，不改任何检查逻辑；新增一个专门的绑定场景覆盖缺失与不一致。

## Risks / Trade-offs

- **漏改调用方导致 D7 红** → 用 `grep` 列出全部调用点逐个核对，最后以 D6/D7 复跑兜底。
- **结束被缺头请求挡住** → 仓库内客户端全部同步；绑定只做常量比较，不引入延迟；新增场景显式断言"带正确头时结束优先"。
- **2.0.0 版本漂移** → `check-contracts.ps1` 同时校验 OpenAPI 与 `buildinfo`，漏一处即失败。
- **批量脚本修改引入无关变更** → 每个脚本只增加请求头参数；提交前逐文件看 diff。

## Migration Plan

无数据库迁移。部署顺序：先发布网关与隐私服务（旧客户端会收到 400/404），再发布客户端；本仓库内两者同批提交，预试点无外部消费者。回滚是还原网关、隐私、客户端与脚本。

## Open Questions

无。

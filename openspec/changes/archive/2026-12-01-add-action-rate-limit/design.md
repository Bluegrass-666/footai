# Design

## Context

- 网关没有任何动作级限流；只有实时票据（Redis，6 次/分）与 WS 消息率。
- Redis 在网关是可选的：未配置时票据路由不注册，服务仍可用。限流不能把 Redis 变成硬依赖。
- W2-A 已有"失败尝试"限制：身份确认 5 次失败作废、恢复 5 次失败锁定。本变更加的是**发起次数**限制，两者目的不同、可以并存。
- 语音服务 `POST /v1/voice-turns` 的请求体带 `session_id`，可在创建回合前按会话计数。
- 控制类端点（结束/暂停/恢复/控制/环境/删除）是用户主权动作，绝不能进入普通配额。

## Goals / Non-Goals

**Goals:**

- 建会话、发起身份确认、发起恢复、提交观察、创建语音回合都有进程内上限。
- 控制类动作永远不受限，且不因限流器出错被挡住。
- 超限可解释：429 + `Retry-After`，语音退回文字。

**Non-Goals:**

- 不引入 Redis/Postgres 共享计数，不做多实例一致（归 60 号）。
- 不限运营发布（已有幂等与权限）与 companion 回合（本轮不做）。
- 不记录 IP、设备标识或用户内容。

## Decisions

### 1. 进程内固定窗口

`packages/gokit/ratelimit` 提供：

```go
type Limiter struct { /* mutex + map[key]*window */ }
func (l *Limiter) Allow(action, key string, limit int, window time.Duration) (bool, time.Duration)
```

返回是否允许，以及窗口结束时建议等待的时长。键为 `action + "\x00" + key`；建会话用常量键 `"session.create"`（没有会话 ID 可做键，且不能记录 IP）。

备选：Redis 共享计数（多实例一致，但引入依赖与失败模式）、Postgres（太重）。单实例试点选进程内，重启清零与多实例放大写进已知边界。

### 2. 固定窗口而非令牌桶

实现简单、可解释；代价是窗口边界可能短时双倍突发。试点阶段接受，阈值调整走新的决策记录。

### 3. 控制类端点不经过限流器

不在中间件里统一挂，而是在四个具体处理器里显式调用限流。这样结束、暂停、控制、环境与删除的代码路径里根本没有限流调用，回归测试也直接断言它们不受影响。

### 4. 网关四个接入点

| 动作 | 键 | 上限 |
|---|---|---|
| `POST /v1/watch-sessions` | 进程常量 | 120/分 |
| `POST /v1/watch-sessions/{id}/identity-requests` | 会话 | 10/小时 |
| `POST /v1/watch-sessions/{id}/recovery/start` | 会话 | 10/小时 |
| `POST /v1/watch-sessions/{id}/observations` | 会话 | 30/分 |

检查放在解请求体之前（建会话除外，无请求体分支），超限直接 429，不触达 store。

### 5. 语音回合创建限流

在 `handleCreate` 解码并校验 `operation_id` 之后、调用 store 之前按 `in.SessionID` 计数，10/分。超限返回 429；客户端本来就有文字输入路径，语音不可用不阻断本场。

### 6. 429 语义

新错误映射 `429 too_many_requests` + `Retry-After`（窗口剩余秒数，向上取整，最少 1）。文案中性："操作太频繁，请稍后再试；本场仍可继续，也可以结束。" 响应体只含 `code/message/request_id`。

与 W2-A 的 `too_many_attempts` 并存：前者是频率，后者是失败次数；两者都是 429，但 `Retry-After` 分别来自窗口与冷却截止时间。

### 7. 契约 2.1.0

上述端点补 429；请求形状不变，属向后兼容的次版本。同步 `buildinfo`、`check-contracts.ps1` 字面量、`contracts/README.md`、`operations/runbooks/realtime.md`。

## Risks / Trade-offs

- **热点比赛误伤正常用户** → 阈值是试点假设，观察误伤后调整；控制类完全豁免，用户永远能结束或静音。
- **窗口边界突发** → 固定窗口的已知代价，记录在案，不在本变更换算法。
- **重启清零 / 多实例放大** → 明确写入交接与规格；生产共享计数归 60 号。
- **与 W2-A 叠加** → 发起次数与失败次数分别计数；测试同时覆盖两条路径。
- **语音客户端不识别 429** → 语音失败已有文字兜底；新增场景断言 429 后文字路径仍可用。

## Migration Plan

无迁移。部署即生效；回退是移除四个接入点与语音限流，计数器不落盘，无需清理。

## Open Questions

无。

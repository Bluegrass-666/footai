# Proposal

## Why

仓库目前只有实时票据（6 次/分）和 WS 消息率，没有按动作类别的限流：会话建立、身份确认发起、恢复发起、观察提交与语音回合都可以被无限次调用。枚举会话、批量建会话、刷观察或刷语音都没有成本。与此同时，结束、静音、删除这类用户主权动作绝不能因为配额被拦住。58 号施工设计 W3 要求的正是这种"按动作类别、控制类豁免"的限制。

## What Changes

- 新增 `packages/gokit/ratelimit`：进程内固定窗口计数，按 `(动作, 键)` 计数，不依赖 Redis 或数据库。
- 网关接入四处：
  - `POST /v1/watch-sessions`：进程级 **120 次/分**（无 IP、无设备标识可记，只能按进程计）；
  - `POST /v1/watch-sessions/{id}/identity-requests`：**10 次/小时/会话**；
  - `POST /v1/watch-sessions/{id}/recovery/start`：**10 次/小时/会话**；
  - `POST /v1/watch-sessions/{id}/observations`：**30 次/分/会话**。
- 语音服务接入：`POST /v1/voice-turns` **10 次/分/观察会话**；超限返回 429，客户端继续用文字。
- 结束、暂停、恢复、控制、设备环境与删除**不设任何普通配额**，不经过限流器。
- 超限统一返回 `429 too_many_requests` + `Retry-After`，文案中性；响应不含用户内容。
- OpenAPI 为上述端点补 429；契约按向后兼容升 **2.1.0**。
- 计数只存动作类别、会话标识与窗口计数；不存文本、音频、IP 或长期用户标识。

**已知边界（写入设计与交接）**：计数在进程内，重启清零；多实例时每个实例各算一份，等于放大约束。单实例试点可接受，生产拓扑与共享计数归 60 号。

## Capabilities

### New Capabilities

- `action-rate-limit`: 按动作类别的短时限制、控制类豁免、429 语义与计数最小化。

### Modified Capabilities

无。

## Impact

- `packages/gokit/ratelimit`（新建）：固定窗口计数与单元测试。
- `services/gateway/cmd/gateway/`：四个动作接入；429 错误映射。
- `services/voice/internal/httpapi/`：回合创建接入；超限退回文字。
- `packages/contracts/openapi/openapi.yaml`、`buildinfo`、`check-contracts.ps1`、`contracts/README.md`、`operations/runbooks/realtime.md`：契约 2.1.0。
- `scripts/scenario-rate-limit.ps1`（新建）：会话内四类动作的超限与控制豁免。
- 不新增数据库迁移、不新增依赖、不改 `FEATURE_*` 默认值。

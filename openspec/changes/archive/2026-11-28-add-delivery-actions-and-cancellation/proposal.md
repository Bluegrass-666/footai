# Proposal

## Why

48 号只做完了判定层（E1）：`services/director` 能回答"现在能不能说"，并把结论写进 `app.decision_record`。但说完就没了——判定为 `deliver` 之后没有投递动作、没有排队、没有撤销路径，会话级快照端点也不存在。

后果是三个具体问题：主动送达只能靠临时拼接，没有可复核的记录；用户静音或结束本场时，已经排在路上的内容没有统一的撤回入口；出了"该撤没撤"的事故，没人能回答是哪一版控制、哪一版事实、在哪一刻失效的。

本变更补上这一段：让判定结果变成可投递、可撤销、可解释的动作，并给出会话级快照。WebSocket 与实时主题仍属 55 号，不在本变更内。

## What Changes

- 新增 `app.delivery_actions`：一次 `deliver` 判定产生一条动作，携带控制版本、事实版本、时效与最终去向。
- 新增入队与只读列表：`POST /v1/watch-sessions/{id}/deliveries`（内部调用，需管理令牌）、`GET /v1/watch-sessions/{id}/deliveries`。
- 四类取消：用户控制（静音/结束/删除/档位收紧）、事实更正（替换）、时效过期（静默）、运行异常（取消）。送达前必须再核对一次控制与事实版本。
- 后台清扫：过期未送达的动作收敛为 `expired`，不补发。
- 新增会话级快照 `GET /v1/watch-sessions/{id}/snapshot`：组合事实状态、比分、防剧透档位、投递策略与说明；未知不得用 `0:0` 冒充。
- 门禁新增 `DA1`/`DA2`/`DA3` 三个阶段。

## Capabilities

### New Capabilities

- `delivery-action`: 一次表达从"判定通过"到"送达或作废"的完整生命周期。包含入队条件、送达前二次核对、四类取消、时效清扫、只读列表与可解释性。
- `session-snapshot`: 本会话可见的最小状态快照，供客户端渲染"当前能不能说、说了什么"的边界。

### Modified Capabilities

无。`eligibility` 的判定语义不变；本变更只消费它的输出。

## Impact

**代码**
- `services/director`：新增 `internal/delivery`（入队、列表、取消、清扫）与三条路由；`decision_record` 写入不变。
- `services/gateway`：新增 `GET /v1/watch-sessions/{id}/snapshot`，调用 facts 的公开快照组合返回。
- `infrastructure/database/migrations/0018_delivery_actions.sql`。
- `packages/contracts`：`openapi.yaml` 1.6.0 → 1.7.0；`events.md` 增 `delivery.queued`/`delivery.delivered`/`delivery.cancelled`；`domain/glossary.md` 增「投递动作」「会话快照」。
- `scripts`：新增 `delivery-scenario.ps1`；`acceptance.ps1` 增 `DA1`/`DA2`/`DA3`；`check-contracts.ps1` 增路径。

**数据**
- 新增 `app.delivery_actions`；不改 `decision_record`、不改 `watch_sessions` 既有列语义。

**非范围**
- WebSocket、实时主题、信封与重连恢复（55 号）。
- 客户端界面与动效（52/53 号）。
- 角色文案生成（50 号已具备，本变更只投递"呈现意图"，不生成正文）。

**依据**
- 方案：`docs/5.AI Coding工程实践/48-实时观察与直播延迟协调.md` §3.3、§6.3、§7.2、§8
- 前序施工设计：`48-实时观察与直播延迟协调-施工设计.md`（E1，已归档）

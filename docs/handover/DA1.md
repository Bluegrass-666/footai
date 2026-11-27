# DA1 交接记录：投递入队与读取

> 结论：**入队链路成立**；取消链在 DA2，快照在 DA3。
> 变更：`add-delivery-actions-and-cancellation`｜记录日期：2026-11-28｜记录人：施工方（AI 协作）｜复核人：待指定

## 交付
- 迁移 `0018_delivery_actions.sql`：动作表 + 两个索引 + 字段注释；只记意图、版本与终态。
- `services/director/internal/delivery`：`Record`（判定记录与动作同一事务）、`List`、`Cancel`、`Deliver`、`ExpireQueued`、`CancelSession`。
- `POST /v1/watch-sessions/{id}/deliveries`（需 `X-Admin-Token`，仅 local 注册）、`GET /v1/watch-sessions/{id}/deliveries`。
- 契约 `1.7.0`；事件 `delivery.queued`；术语「投递动作」「会话快照」。

## 已证实
- 缺令牌 404；deliver 入队 201 且 `state=queued`，记录建立时的 control/fact 版本。
- 非 deliver（会话安静 → `cancel/muted`）返回 409 `not_deliverable` 且不建动作。
- 列表只返回本会话动作；响应字段白名单（无 payload/source）。
- 动作写入失败时判定记录一并回滚（数据库用例 `TestRecordRollsBackBothInserts`）。
- 路径中的会话标识优先于请求体，避免写入被指向别的会话。

## 未验证 / 限制
- 入队端点只在 local 注册；非 local 没有任何入口（属后续运营面）。
- 判定输入沿用 E1 的装配逻辑，本文件内复制了一份组装代码（与 `eligibility.go` 同源），后续若要统一需要重构。

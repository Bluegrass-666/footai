# DA2 交接记录：取消链与时效

> 结论：**四类失效收敛成立**。
> 变更：`add-delivery-actions-and-cancellation`｜记录日期：2026-11-28｜记录人：施工方（AI 协作）｜复核人：待指定

## 交付
- `POST .../deliveries/{action_id}/cancel`（幂等）与 `POST .../deliveries/{action_id}/deliver`（送达前核对）。
- 后台清扫：每 30 秒把过期未送达动作收敛为 `expired`。
- 版本核对：控制版本变化 → `cancelled/control_version_changed`；事实推进 → `replaced/fact_superseded`；过期 → `expired`。

## 已证实
- 连续两次取消结果相同，记录不被改写。
- 会话结束后队列里不再有 `queued`。
- 送达前推进控制版本，动作被取消而不是照发。
- 过期动作在清扫周期后变 `expired`，没有补发路径。

## 未验证 / 限制
- "用户静音"目前通过控制版本间接生效（静音会推进 `control_version`），没有单独的静音事件直达取消入口。
- 清扫周期 30 秒，最长可迟到 30 秒才收敛；生产前需要按 48 §8.3 的预算重新定周期。

## 共存检查（任务 6.2）

`scripts/coexist-scenario.ps1` 在同一会话里同时跑问答与投递，6/6 通过：
投递过期清扫不影响已呈现的问答回合；取消问答回合不改投递终态；两条链路的读取字段互不串。

# DA3 交接记录：会话级快照

> 结论：**读取路径成立**；不涉及投递与推送。
> 变更：`add-delivery-actions-and-cancellation`｜记录日期：2026-11-28｜记录人：施工方（AI 协作）｜复核人：待指定

## 交付
- `GET /v1/watch-sessions/{id}/snapshot`（gateway 8080），组合会话档位与 facts 公开投影。
- `services/gateway/internal/snapshot`：纯函数 `Build`；`services/gateway/internal/factsclient` 只读客户端（800ms 超时）。
- 契约 `1.7.0` 的 `SessionSnapshot`；`delivery_policy` 按档位给出 `hold_key_events`/`deliver_low_disturbance`/`deliver_confirmed_only`。

## 已证实
- 已确认：给比分、给版本、给策略。
- 等待/冲突：`fact_status` 正确且比分**为空**，不用 0:0 冒充。
- facts 不可达：降级 `unavailable`，不返回上一次比分。
- 会话结束：410，投递策略为空。

## 未验证 / 限制
- 非 local 环境的文案与策略没有产品复核。
- 快照不包含观看前沿（属 48 的资格判定，不由本端点推断）。

# Design

## Context

- `eligibility` 已把事实状态、控制版本、防剧透与用户观察合成判定；`delivery` 已绑定 `fact_version/control_version`、有过期与取消链。
- `delivery_actions` 没有文案字段；客户端目前不消费投递。
- 会话控制已有 quiet/text_only/low_motion/spoiler_mode；没有「允许主动」。
- `safety.proactive` 是暂停开关，不是用户授权。
- 客户端每 5 秒轮询快照；companion 打开回合时调用 gateway `GetSession`，会刷新 `last_seen_at`。

## Goals / Non-Goals

**Goals**

- 双重授权、单一节点、模板文案、硬配额、立即急停。
- 复用既有 eligibility/delivery，不新造投递通道。

**Non-Goals**

- 模型生成、其他节点、主动声音、跨场偏好、赛后推送。

## Decisions

### D1. 双重开关

`FEATURE_PROACTIVE_COMPANION`（部署）与会话 `allow_proactive`（用户）同时为真；`safety.proactive` 暂停再与之取「与」。任一为假不产生投递。备选「只用部署开关」被否：违反用户授权优先。

### D2. 客户端轮询投递，同时作为本场登记

客户端每 5 秒 `GET /v1/watch-sessions/{id}/deliveries`；director 在读到时把会话登记进内存（session→match/control/last_seen）。新投递返回后客户端按 `action_id` 去重展示一次。备选「新增消息总线」被否：演示单实例，不值得。

### D3. director 轮询事实并生成模板投递

watcher 每 5 秒对登记会话读取 facts `companion-snapshot`（会话范围，尊重可见性），记录 `snapshot_version` 与比分。发现新确认进球（版本推进且比分变化、`state=confirmed`）时：资格判定 → 配额 → 生成模板文案 → 入队 delivery（intent=key_fact，绑定 fact_version/control_version，过期 60 秒）。

### D4. 配额与「用户刚说话」

内存按会话记录：已投递数（≤2）、上次投递时间（≥90 秒）。「用户 30 秒内说过话」用 gateway `last_seen_at` 判断：companion 打开回合时已刷新；director 通过新增的只读端点 `GET /v1/watch-sessions/{id}/state` 读取，**该端点不刷新 last_seen**，避免 director 自己的轮询把时间刷新。

### D5. 模板文案加列

迁移 `0030` 给 `delivery_actions` 增加可空 `copy` 文本列（系统模板，不含用户内容，随会话删除）；契约 `DeliveryAction` 增加 `copy`。模板常量集中登记：
- 有比分：`进球确认了，主队 {h}:{a} 客队。`
- 无比分：`进球确认了，比分还在核对。`

### D6. 抑制优先级

结束/暂停 > 安静/低动态 > 共享显示 > 未授权/暂停 > 冲突/待确认/不可见 > 配额/冷却 > 用户刚说话。`text_only` 是静音，不阻止纯文字提醒。抑制原因写 `reason_code`，便于复盘。

### D7. 急停

关闭授权推进控制版本；director 在下一次轮询把未送达动作取消。客户端立即隐藏开关并停止展示未读投递。

### D8. 契约 2.6.0 纯增量

新增 `allow_proactive`、`copy`、只读会话状态端点；旧客户端忽略。

## Risks / Trade-offs

- [轮询成本] → 单实例、会话数少；5 秒一次可接受。
- [内存登记丢失] → 客户端下一次轮询重新登记；去重依赖 delivery 表的 fact_version 查询。
- [last_seen 被其他请求刷新] → 宁可少发；不放过。
- [模板生硬] → 第一版接受；需要自然措辞时再上模型与门禁。
- [多实例] → 登记与配额不共享；演示单实例，生产需粘性或共享存储（记录为限制）。

## Migration Plan

1. 迁移 0030（两列）与契约先行。
2. 部署 gateway/director，开启部署开关（演示环境单独决定）。
3. 前端部署；用户默认未授权。
4. 回退：关闭部署开关或隐藏客户端开关；队列动作取消；列保留但无人读取。

## Open Questions

- 演示环境是否开启 `FEATURE_PROACTIVE_COMPANION`（产品决定，默认 false）。
- 若需要更自然的措辞，何时引入模型生成与门禁。

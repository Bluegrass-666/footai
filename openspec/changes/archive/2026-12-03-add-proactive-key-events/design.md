# Design

## Context

- `proactive-alert` 当前只按比分变化推断进球；watcher 维护 `snapshot_version` 与比分基线。
- `recent_events` 只含已确认/更正后事件且排除撤回；无法表达「刚才那条被更正」。
- `delivery_actions` 没有 `event_key`，无法判断本会话是否推送过某事件。
- 会话控制已有 `allow_proactive` 总开关；没有分类。
- 事实槽位已支持 `card_event`（red）与 `referee_decision`（penalty_awarded/retracted/var_review）。

## Goals / Non-Goals

**Goals**

- 事件级 diff：进球、红牌、点球/VAR、已推送事件的更正/撤回。
- 分类授权与优先级配额；默认只开进球。
- 更正只针对已送达事件。

**Non-Goals**

- 黄牌/换人默认推送、全部事件推送、模型生成、主动声音。

## Decisions

### D1. 快照新增 recent_changes

facts 复用 `collapseEvents`，返回最多 20 条变更（含 corrected/retracted），字段：`event_key、slot、kind、status、minute、team、detail、position`。`recent_events` 保持原语义（只含可引用事件）。备选「让 recent_events 含撤回」被否：companion 问答不得引用撤回事件。

### D2. watcher 改为事件级 diff

每次 tick 读取 `recent_changes`，按 `(event_key, status)` 维护已见集合。新出现的条目按 `kind/status` 映射到触发类别：
- `goal` confirmed → goal
- `card_event` + red confirmed → key_decision
- `referee_decision` confirmed（penalty_awarded/retracted/var_review）→ key_decision
- 任何 `corrected/retracted` 且本会话已送达该 `event_key` → correction
- 其它（yellow/second_yellow/substitution/stage/end）→ 不触发

### D3. 分类授权

迁移 `0031` 给会话控制增加 `proactive_kinds jsonb NOT NULL DEFAULT '["goal"]'`；取值子集 `goal/key_decision/correction`。控制更新校验元素合法。生效条件：部署开关 ∧ `allow_proactive` ∧ `proactive_kinds` 含对应类别 ∧ safety.proactive 关闭。

### D4. 配额与优先级

总量 3 条/场，间隔 90 秒。每 tick 若有多条候选，按优先级排序后取最高：goal > key_decision > correction > 其它（其它不触发）。配额满时抑制低优先级并记录原因。

### D5. 更正链路与去重

`delivery_actions` 增加 `event_key` 可空列。入队时写入；更正文案用 `reason_code='proactive_correction'`，其余用 `proactive_<kind>`。去重查询按 `(session_id, event_key, reason_code)`，避免同一事件同一状态重复提醒。更正前先查本会话是否存在该 `event_key` 的已送达记录；不存在则不提醒。

### D6. 模板登记

- goal：`进球确认了，主队 {h}:{a} 客队。`
- red：`{队}吃到红牌。`
- penalty_awarded：`判了点球，{队}。`
- penalty_retracted：`刚才的点球判罚被撤销了。`
- var_review：`VAR 正在复核一次判罚。`
- correction：`此前那条已更正，现比分 {h}:{a}。`
- retraction：`此前那条已撤回。`
文案不含来源、候选或争议细节。

### D7. 客户端分类选择

进入页总开关下增加三个复选项：进球、关键判罚、更正。默认只勾进球。房间内「关闭主动提醒」保持总急停；分类变更走 `PATCH /controls` 的 `proactive_kinds`。

### D8. 契约 2.7.0 纯增量

controls 新增 `proactive_kinds`；快照新增 `recent_changes`；DeliveryAction 新增 `event_key`。

## Risks / Trade-offs

- [提醒变多] → 默认只开进球；key_decision 需显式勾选；总量 3。
- [更正链路的送达判断] → 依赖投递表 `event_key`；历史投递无该字段时视为未送达，宁可少提醒。
- [事件 diff 乱序] → 以 `(event_key,status)` 集合去重，不依赖顺序。
- [recent_changes 截断] → 20 条覆盖单场；更早变更不提醒。

## Migration Plan

1. 迁移 0031 与契约先行。
2. 部署 facts/gateway/director；分类默认只含 goal，行为与现状一致。
3. 前端部署分类选择；旧客户端只看到总开关。
4. 回退：关闭部署开关或取消分类；投递表 `event_key` 保留但无人读取。

## Open Questions

- 黄牌/换人是否作为后续可选类别（当前明确不做）。
- 更正提醒是否需要延迟窗口（当前立即）。

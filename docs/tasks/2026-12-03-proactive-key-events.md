# 任务契约：主动提醒扩展到关键判罚与更正

> 前置：`add-proactive-goal-alert` 已归档并部署（进球-only、双重开关、配额、模板）。
> 本任务把触发面扩到红牌、点球/VAR 与「已推送事件的更正/撤回」，并引入分类授权。

## 1. 任务名称

**PR-2：关键判罚与更正主动提醒**

## 2. 用户结果

用户在授权「进球 / 关键判罚 / 更正」后：红牌、点球判给/撤销、VAR 改判会被简短提醒；此前推送过的提醒如果被更正或撤回，会收到一条「刚才那条已更正/已撤回」，不会悄悄改掉。黄牌与换人默认不推。

## 3. 为什么现在做

用户要求主动提醒覆盖时间线的关键判罚与更正。只推进球会让「主动回应」在演示里显得单薄；而更正提醒是事实可信承诺的一部分，不能只在时间线里体现。

## 4. 允许改动的模块

| 模块 | 改动 |
|---|---|
| `packages/contracts/openapi/openapi.yaml`、`README.md` | 会话控制增加 `proactive_kinds`；快照增加 `recent_changes`；投递增加 `event_key`；契约 2.6.0 → 2.7.0（纯增量） |
| `infrastructure/database/migrations/0031_proactive_kinds.sql` | 会话控制增加 `proactive_kinds` JSONB（默认 `["goal"]`）；`delivery_actions` 增加 `event_key` 可空列 |
| `services/gateway` | controls 接受并校验 `proactive_kinds`；会话读取返回 |
| `services/facts` | companion-snapshot 增加有界 `recent_changes`（含 confirmed/corrected/retracted、event_key、kind、detail） |
| `services/director` | 事件级 diff、分类与优先级、更正链路（只对已推送事件）、模板登记、配额 |
| `apps/companion_client` | 分类多选（进球/关键判罚/更正）、展示、急停 |
| `packages/evaluation/cases`、`scripts` | 合成场景与断言 |
| `docs/tasks/`、`docs/handover/` | 契约与交付 |

## 5. 明确禁止

- 黄牌、换人默认推送；只能作为可选类别，默认关
- 模型生成主动内容；仍用登记模板
- 主动声音、强舞台动作、赛后推送
- 对未推送过的事件发「更正」提醒；更正只能针对本会话已送达的事件
- 把候选/待确认/不可见事件说成结论
- 改变 `FEATURE_*` 默认值；新增用户资料类别
- 跨场引用、长期行为画像

## 6. 输入事实与不确定项

- 现有 watcher 只按比分变化推断进球；需要改为按 `snapshot_version` + `recent_changes` 做事件级 diff。
- `recent_events` 只含已确认/更正后事件且排除撤回；更正链路需要新的 `recent_changes`。
- 事实槽位：`card_event` 的 `card` 枚举含 `red`；`referee_decision` 的 `decision` 含 `penalty_awarded/penalty_retracted/var_review`。
- 投递表当前没有 `event_key`，无法判断「是否推送过原事件」。

**不确定项与保守默认**

| 不确定项 | 默认 | 何时停下 |
|---|---|---|
| 分类授权存储 | `proactive_kinds` JSONB，取值 `goal/key_decision/correction`，默认 `["goal"]` | 需要任意组合或优先级排序时另议 |
| 推送面 | 进球、红牌、点球判给/撤销、VAR；黄牌/换人默认关 | 需要全部事件时另议 |
| 配额 | 总量 3 条/场，间隔 90 秒；优先级：进球 > 红牌/点球 > 更正 > 其它 | 需要按类别独立配额时另议 |
| 更正范围 | 只对「本会话已送达过该 event_key」的更正/撤回提醒 | 需要更早历史时另议 |
| 文案 | 每类一条固定模板；更正模板含「此前那条」 | 需要更自然措辞时另开合同 |

## 7. 状态与合同变化

- `PATCH /controls` 增加 `proactive_kinds`（数组，元素来自 `goal/key_decision/correction`）；`allow_proactive` 保留为总开关，两者取「与」。
- companion-snapshot 增加 `recent_changes`：`[{event_key, slot, kind, status, minute, team, detail, position}]`，有界 20，含撤回。
- delivery_actions 增加 `event_key`；同一 `event_key + status` 只投一次。
- 契约 2.7.0（纯增量）。

## 8. 可访问与隐私要求

- 分类选择与提醒均为文字；读屏可读。
- 提醒不含候选、来源或用户资料；更正文案只说明「哪条被改了」，不倾倒内部细节。
- 关闭总开关立即停止并取消排队；关闭某类只停止该类。

## 9. 验收情境

| # | 情境 | 期望 |
|---|---|---|
| K1 | 授权 goal | 进球提醒照旧 |
| K2 | 授权 key_decision + 红牌确认 | 收到「红牌」模板，含队伍/球员 |
| K3 | 点球判给/撤销 | 收到对应模板；撤销不冒充新判罚 |
| K4 | 未授权 key_decision | 红牌不提醒，进球照常 |
| K5 | 更正已推送进球 | 收到「此前那条已更正」；未推送过则不提醒 |
| K6 | 撤回已推送事件 | 收到「已撤回」；时间线保留记录 |
| K7 | 黄牌/换人 | 默认不提醒 |
| K8 | 配额 3 条 | 第 4 条不再提醒；高优先级先占 |
| K9 | 安静/结束/严格防剧透 | 一律不主动 |
| K10 | 急停 | 关闭总开关立即取消排队 |

## 10. 失败、取消与回退

- recent_changes 不可用：不主动，记录原因。
- 更正找不到原投递：不提醒（避免把没说过的事说成「刚才那条」）。
- 回退：关闭部署开关或隐藏分类；迁移列保留；已排队动作取消。

## 11. 本地运行命令

```powershell
go build ./packages/gokit/... ./services/gateway/... ./services/facts/... ./services/director/...
go test ./services/gateway/... ./services/facts/... ./services/director/...
pwsh scripts/check-contracts.ps1
pwsh scripts/check-migrations.ps1
cd apps/companion_client; flutter analyze; flutter test
```

## 12. 交付物

- 契约 2.7.0、迁移 0031、facts `recent_changes`
- director 事件 diff/分类/优先级/更正链路/模板
- 客户端分类选择与展示
- K1–K10 用例与命令结果
- 部署与回退记录

## 13. 停止条件

- 需要黄牌/换人默认推送或全部事件推送
- 需要模型生成或主动声音
- 需要对未推送事件发更正，或跨会话更正
- 需要改变 `FEATURE_*` 默认值或新增资料类别
- 任一门禁失败或验收情境无法通过

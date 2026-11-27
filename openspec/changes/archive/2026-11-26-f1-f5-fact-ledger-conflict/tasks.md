# Tasks

> 状态说明：47 施工设计、DEC-0006 与术语同步已完成；F1–F5 实现尚未开始。

## 0. 规划与决策

- [x] 0.1 写 `47-比赛事实账本与冲突调和-施工设计.md`
- [x] 0.2 写 `DEC-0006-conflict-wait-first.md` 并加入账本索引
- [x] 0.3 术语三处同步：附录A、`CONTEXT.md`、`glossary.md`

## 1. F1 账本模型与契约

- [x] 1.1 迁移 `0011`：`fact_ledger_entries`、`conflict_clusters`、`conflict_members`
- [x] 1.2 `match_snapshots` 增 `ledger_position`、`completeness`、`note`
- [x] 1.3 OpenAPI 1.2.0：赛程字段、快照字段、管理端点
- [x] 1.4 `events.md` 增 `fact.candidate/confirmed/corrected/retracted/conflict`
- [x] 1.5 验证空库/已有库迁移与契约检查

## 2. F2 候选与确认

- [x] 2.1 `services/facts/internal/ledger`：条目模型、位置、幂等
- [x] 2.2 候选 fixture 读取与槽位/载荷校验
- [x] 2.3 无冲突自动确认；重复 `event_key` 只计一次
- [x] 2.4 初版投影与快照写入
- [x] 2.5 `scripts/apply-candidate.ps1 [-DryRun]`
- [x] 2.6 `scenario-goal-confirmation.ps1`、`scenario-duplicate-candidate.ps1`

## 3. F3 冲突与裁决

- [x] 3.1 冲突簇建立、成员引用、`waiting`
- [x] 3.2 快照 `conflicted` 与最后确认值
- [x] 3.3 管理端点（local + token + 幂等）与 `ledger-resolve.ps1`
- [x] 3.4 并发裁决只一个生效
- [x] 3.5 `scenario-score-conflict.ps1`、`scenario-concurrent-resolution.ps1`

## 4. F4 更正、撤回与回放

- [x] 4.1 `corrected` / `retracted` 条目与关联
- [x] 4.2 从零回放；比分、阶段、终场不变量
- [x] 4.3 快照 `corrected`/`retracted` 与 `note`
- [x] 4.4 `scenario-goal-retraction.ps1`、`scenario-reconnect-after-correction.ps1`

## 5. F5 用户端与放行

- [x] 5.1 客户端显示比分与四种完整性状态
- [x] 5.2 进入页与房间页读取快照；无推送
- [x] 5.3 `acceptance.ps1` 增加 F1–F5 并运行全量
- [x] 5.4 写 `docs/handover/F1.md` … `F5.md`
- [x] 5.5 反向演练六项有结论
- [x] 5.6 打标签 `f1-ledger` … `f5-release`

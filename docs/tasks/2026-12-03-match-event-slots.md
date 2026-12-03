# 任务契约：新增比赛事件槽位（红黄牌、换人、裁判判罚）

> 前置：`add-replay-fact-stream` 已归档并部署；客户端时间线已上线，但只渲染 `match_stage / goal_event / match_end`。
> 依据：`47 §2.3`（红黄牌/关键判罚属首轮优先槽位）、`23 §5.4`（事件时间线）、`00-产品全貌 §8`（事实与候选分层）。

## 1. 任务名称

**F-EVENTS-1：比赛事件槽位扩展**

## 2. 用户结果

观众在时间线里能看到红黄牌、换人、点球与关键判罚，并可按分钟顺序理解比赛；提问「谁被换下」「谁吃牌」「那个点球算不算」时，角色只引用已确认事件。有争议或未确认的判罚显示为「确认中/已更正/已撤回」，不被说成结论。

## 3. 为什么现在做

时间线 UI 已上线，但没有内容可看——事实槽位只有进球、阶段、终场。用户明确要求颗粒度到人员变动、裁判判罚与球场争议；这三类正是「场上发生了什么」的主体。

## 4. 允许改动的模块

| 模块 | 改动 |
|---|---|
| `packages/contracts/openapi/openapi.yaml`、`README.md` | 时间线与快照 schema 增加事件类型与可选详情字段；契约 2.2.0 → 2.3.0（纯增量） |
| `services/facts/internal/ledger` | 新增槽位常量、载荷结构与校验；可累加槽位规则 |
| `services/facts/internal/store` | 可累加槽位的冲突/去重规则；companion 有界事件列表；时间线 kind 与详情映射 |
| `services/facts/cmd/facts` | companion-snapshot 与 timeline 响应增加事件列表/详情 |
| `infrastructure/database/migrations/0028_event_slots.sql` | 扩展账本与冲突簇的槽位 CHECK 约束；不改表结构 |
| `services/companion/internal/factsclient`、`services/companion/internal/llm`、`services/companion/internal/gate` | 读取有界事件列表；提示词与门禁允许引用这些事件，且不得把待确认说成结论 |
| `services/facts/{cmd/replay-stream,internal/replay}` | 脚本白名单、稳定键与回放支持 |
| `apps/companion_client/lib/match_room` | 新 kind 的中文类型与详情展示；未知 kind 仍中性降级 |
| `packages/evaluation/cases`、`scripts` | 合成用例与场景脚本 |
| `docs/tasks/`、`docs/handover/` | 契约与交付记录 |

## 5. 明确禁止

- 真实供应商、外部网络请求、真实赛事数据
- 球员照片、伤情、医疗信息或任何非公开个人资料
- 首发阵容、阵型、赛前名单（属 fixture/赛程域，不在本任务）
- 改变进球计分、比分投影、阶段推进语义
- 用户观察、语音、会话内容进入事实域
- `FEATURE_*` 默认值
- `director`、`voice`、`tts`、`gateway`、`privacy`、删除路径
- 把「争议」建成独立事件类型

## 6. 输入事实与不确定项

**已确认事实**

- 账本槽位白名单在 `0011_fact_ledger.sql` 的 CHECK 中：`match_stage / goal_event / match_end`；冲突簇 CHECK 同。
- `findConflict` 对非进球槽位按「载荷不同即互斥」处理——新增可累加事件若沿用此规则会互相冲突，必须区分「可累加事件」与「状态槽位」。
- `companion-snapshot` 每槽位只取最近一条，无法表达「整场事件」；提示词与门禁只认识槽位名。
- 时间线接口已按账本位置返回确认/更正/撤回条目；客户端按分钟排序。

**建议的槽位与载荷（待确认）**

| 槽位 | 性质 | 最小载荷 |
|---|---|---|
| `card_event` | 可累加 | `team`、`minute`、`player`、`card: yellow/second_yellow/red`、`event_key` |
| `substitution` | 可累加 | `team`、`minute`、`player_in`、`player_out`、`event_key` |
| `referee_decision` | 可累加 + 可撤回 | `team?`、`minute`、`decision: penalty_awarded/penalty_retracted/var_review`、`event_key` |

**不确定项与保守默认**

| 不确定项 | 保守默认 | 何时停下 |
|---|---|---|
| 可累加去重 | 同一槽位内按 `event_key` 去重；同键不同内容建冲突簇 | 需要合并规则时停止 |
| 裁判判罚枚举 | 只做点球判给/撤销与 VAR 复核三种；不做越位、犯规细节 | 需要更多判罚类型时另立合同 |
| 球员姓名 | 只存公开姓名文本，不存照片、号码以外的个人资料 | 来源许可不允许时停止 |
| companion 事件列表长度 | 最近 20 条已确认事件，按分钟倒序 | 需要更长上下文时另议 |
| 争议表达 | 用事件状态（确认中/冲突/已更正/已撤回）+ 中性文案，不新增类型 | 产品要求独立「争议」类型时停止 |
| 回放自动确认 | 沿用合成来源无冲突自动确认 | 要求人工复核时改口径 |

## 7. 状态与合同变化

- 账本槽位集合扩为六类：`match_stage`、`goal_event`、`match_end`、`card_event`、`substitution`、`referee_decision`。
- **可累加槽位**（goal/card/substitution/referee_decision）：只有同 `event_key` 且内容矛盾才冲突；不同事件并存。
- **状态槽位**（stage/end）：保持现有互斥语义，阶段推进仍归运营。
- 非进球槽位不改比分；更正/撤回只追加条目。
- `companion-snapshot` 增加 `recent_events`（有界、按分钟倒序、只含已确认与更正后状态；待确认只给类型与原因）。
- 时间线 `kind` 增加 `card / substitution / decision`；可选 `detail`（球员、牌色、判罚类型）。
- 契约 2.2.0 → 2.3.0（纯增量）。

## 8. 可访问与隐私要求

- 状态与类型都用文字；颜色不是唯一区分。
- 不展示球员照片、伤情、联系方式或任何非公开资料。
- 只存公开比赛事实；不关联用户、会话或观察。
- 待确认事件只给「类型 + 原因」，不给候选内容。

## 9. 验收情境

| # | 情境 | 期望 |
|---|---|---|
| E1 | 黄牌 | 时间线出现「第 N 分钟 黄牌 · 主队 · 球员名 · 已确认」；比分不变 |
| E2 | 换人 | 时间线出现「换人 · 球员上/下」；比分不变 |
| E3 | 点球判给 | 时间线出现「判罚 · 点球」；比分不变；角色问答可引用 |
| E4 | 两张黄牌 | 同槽位两条事件并存，不互相冲突 |
| E5 | 同 event_key 重复 | 幂等：不重复显示，不重复计数 |
| E6 | 同 event_key 不同内容 | 建冲突簇；时间线显示确认中；角色不得断言 |
| E7 | 撤回黄牌 | 事件状态变「已撤回」；时间线保留记录；问答不再引用 |
| E8 | 问答 | 「谁被换下」「谁吃牌」只引用 `recent_events` 中已确认事件 |
| E9 | 旧客户端 | 新 kind 在旧 UI 中性显示为「事件」，不崩溃 |
| E10 | 回放 | 脚本可投递三类新事件；重复运行 unchanged |

## 10. 失败、取消与回退

- 冲突未决：保持等待，不推进确定性表达；时间线显示确认中。
- 来源停用：写入被拒绝，读侧保留既有事件。
- 回退：代码回退删除新槽位与映射；迁移只改 CHECK 约束，回退需另立迁移（不删除已有事件）；来源可置 stopped。
- 旧客户端不受影响（纯增量）。

## 11. 本地运行命令

```powershell
go build ./packages/gokit/... ./services/facts/... ./services/companion/...
go test ./services/facts/... ./services/companion/...
pwsh scripts/check-contracts.ps1
pwsh scripts/replay-stream.ps1 -Script packages/evaluation/cases/fixtures/replay-events-demo.json -DryRun
cd apps/companion_client; flutter analyze; flutter test
```

## 12. 交付物

- 任务契约与 OpenSpec change
- 契约 2.3.0、迁移 0028、槽位与载荷实现、可累加冲突规则
- companion 有界事件列表与门禁、提示词调整
- 时间线与客户端类型映射
- 合成回放脚本与 E1–E10 用例
- 命令结果、部署步骤与回退方法

## 13. 停止条件

- 需要首发阵容、伤情、球员照片或其他新资料类别
- 需要真实供应商或改变来源准入
- 需要把「争议」建成事实类型，或把候选判罚说成结论
- 需要改变进球计分或阶段推进语义
- 需要改 director/voice/tts/gateway/privacy
- 任一门禁失败或验收情境无法通过

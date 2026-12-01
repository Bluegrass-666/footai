# Design

## Context

见 `proposal.md` 的 Why。设计受以下现状约束：

- CP5a 已交付 `services/director/internal/stage`（三档可见性、按会话一行的 `app.stage_config`、派生收敛）与客户端 `lib/stage`（控制器 + 静态占位）。
- 事实侧：`GET /v1/matches/{id}/companion-snapshot` 给 `pending_slots`、`confirmed_slots`、`snapshot_version`；director 的 `eligibility` 已有"能不能说"的判定与 `app.decision_record`。
- 回合侧：companion 的 `reply.ready` 带 `class`；`deterministic` 分类在 `plan.Classify`。
- 52 号施工设计已定：动作目录放 `packages/contracts/stage/actions.md`、台账放 `packages/assets/ledger.json`、四轮切分、动作上限 L1。
- 动作门未开：L2 不可用，`reaction` 状态的合法输入暂缺。

## Goals / Non-Goals

**Goals:**

- 状态只由已确认事实与会话控制推导，可表驱动测试。
- 目录是唯一动作来源，目录外一律 `no_motion`。
- 同一事实版本只反应一次；打断后本场收缩。

**Non-Goals:**

- L2/L3、真渲染、口型、音效。
- 表演计划的事件与端侧核对（CP5c）。
- 资产下架与降级演练（CP5d）。

## Decisions

### D1 状态机是纯函数，输入只有三样

`stage.DeriveState(control, factState, userBusy) State`：`control`（安静/低动态/可见性/结束）、`factState`（确认 / 待确认 / 冲突 / 已更正）、`userBusy`（用户是否正在输入或阅读回复）。

- 备选：让状态机读候选事实。否——候选一旦能驱动状态，待确认就可能被演成结论；这正是 52 §4.2 要防的。
- 备选：用模型判断"该什么状态"。否——状态决定动作强度，必须可复现。
- 代价：状态数量少、表达力有限；首轮只需要这么多。

### D2 目录是文档 + 代码双份，以文档为准

`packages/contracts/stage/actions.md` 定义目录；`services/director/internal/stage/catalog.go` 内嵌同一份数据，并有单测校验两者一致（动作标识、强度、时长、回退）。

- 备选：只放代码。否——目录要被产品评审，代码不是评审材料。
- 备选：运行时读 Markdown。否——解析 Markdown 不值得，且会让运行时依赖文档格式。
- 代价：双份维护；用单测把漂移变成失败。

### D3 去重键是 `fact_snapshot_version + action_id`，存在内存

去重与冷却窗口放 director 内存（与会话同生命周期），不落库。

- 备选：落库。否——这是"这一刻该不该再演一次"的运行期判断，重启后重来一次是可接受的（且更保守：重启后不补播）。
- 代价：多实例部署需要粘性会话；MVP 单实例，写进交接卡。

### D4 台账首版只有占位资产

`packages/assets/ledger.json` 收录 `placeholder_static`、`placeholder_compact` 两条自制资产，字段齐全（`rights_basis: self-made`、`withdrawal_action`、`fallback_asset`）。

- 备选：先留空。否——`check-assets.ps1` 需要非空才有意义；目录动作也必须引用到资产。
- 代价：台账看起来"只有一个占位"，但这是授权门的真实状态，不是省略。

### D5 `compact` 的差别只在 L1 动作

`static` 恒定静态；`compact` 允许目录内 L1 动作（本轮的 L1 只是占位组件上的状态文字与极简指示，不含任何动画库）。

- 备选：本轮就给 compact 加动画。否——渲染门未开，动画会绕过性能预算的验证。
- 代价：用户可能仍感觉两者差别不明显；文案说明。

## Risks / Trade-offs

- **目录与实现漂移** → 双份一致性单测（D2）。
- **去重只存内存，多实例会重复** → 交接卡写明"单实例假设"；多实例前需要落库或粘性会话。
- **状态机误判导致该等的时候动作了** → 事实状态输入只取"确认/待确认/冲突/已更正"四值，且待确认优先于任何动作；st6 硬门。
- **打断后收缩被理解成永久惩罚** → 收缩只作用本场，换场恢复；文案不解释、不道歉。

## Migration Plan

1. 合同先行：`actions.md`、`StageConfig` 增 `state` 与 `last_action`，升次版本。
2. `catalog.go` 与一致性单测；状态机与去重。
3. 客户端按状态渲染差异（静态文字级别）。
4. `check-assets.ps1` + 台账首版。
5. 回滚：关掉目录装载即回到 CP5a 行为（只有可见性，无动作）。

## Open Questions

- 冷却窗口的具体毫秒数（同类动作间隔）按 L1 时长定，实现时用目录里的 `cooldown_ms` 字段表达，不影响合同形状。
- 是否需要在界面上显示"角色正在等待"这类状态文字，属于文案，不影响状态机。

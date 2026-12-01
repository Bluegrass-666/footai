# Tasks

## 1. 合同与目录

- [x] 1.1 新增 `packages/contracts/stage/actions.md`：只收 L0/L1 动作，每项含 `action_id`、强度、触发条件、最大时长、冷却、禁止情境、引用资产与回退；验证：与 `catalog.go` 的一致性单测通过
- [x] 1.2 `StageConfig` 增加 `state`（六态）与 `last_action` 字段，`info.version` 升次版本；验证：`check-contracts.ps1` 通过，`/version` 一致
- [x] 1.3 `packages/contracts/domain/glossary.md` 登记「表演状态 / `stage_state`」「动作目录 / `action_catalog`」；验证：术语检查通过

## 2. 状态机

- [x] 2.1 新增 `services/director/internal/stage/state.go`：`DeriveState(control, factState, userBusy)` 为纯函数，覆盖六态与优先级（结束 > 安静/低动态 > 用户输入 > 待确认 > 基线）；验证：表驱动单测覆盖全部输入组合
- [x] 2.2 `reaction` 在动作门未开时 MUST 不可达；验证：单测断言任何输入都不会返回 `reaction`
- [x] 2.3 待确认/冲突优先于任何动作；验证：单测 + st6

## 3. 目录装载与去重

- [x] 3.1 新增 `services/director/internal/stage/catalog.go`：目录结构、装载与校验（标识唯一、强度只 L0/L1、时长与冷却为正）；验证：单测覆盖重复标识与非法强度
- [x] 3.2 目录与 `actions.md` 一致性单测：解析 Markdown 表格，逐项比对；验证：改动任一份而不同步另一份时测试失败
- [x] 3.3 去重与冷却：同一 `fact_snapshot_version + action_id` 只执行一次，同类动作按 `cooldown_ms` 抑制；验证：单测覆盖重复投递与冷却窗口
- [x] 3.4 用户打断后本场收缩同类动作；验证：单测 + st9

## 4. 资产台账与校验

- [x] 4.1 新增 `packages/assets/ledger.json`：登记 `placeholder_static`、`placeholder_compact` 两条自制资产，字段齐全（`rights_basis`、`permitted_uses`、`expiry_or_review_date`、`fallback_asset`、`withdrawal_action`）；验证：文件可解析且字段齐全
- [x] 4.2 新增 `scripts/check-assets.ps1`：校验字段完整、引用完整（目录里的资产都在台账）、未过期、有回退；验证：故意删掉一条资产时脚本返回非零
- [x] 4.3 目录引用的资产缺失或过期时该动作不可用（`no_motion`）；验证：单测 + st10

## 5. 用户端

- [x] 5.1 `apps/companion_client/lib/stage/*` 按 `state` 渲染差异（等待/安静/收束各自一句状态文字，不引入动画库）；验证：`flutter analyze` 通过
- [x] 5.2 `compact` 与 `static` 在目录有 L1 动作时呈现不同文案；验证：单测或走查
- [x] 5.3 状态文字不含关系化表述；验证：文案快照断言

## 6. 场景与门禁

- [x] 6.1 `scripts/stage-scenario.ps1` 增 `st6..st10`；验证：逐个返回 0
- [x] 6.2 覆盖 st6（待确认 → `awaiting`，无 reaction 动作）、st7（已确认且允许 → 一次 L1 后回 baseline）、st8（同一快照版本重复投递只执行一次）、st9（打断后本场同类动作不再触发）、st10（目录动作引用的资产缺失 → `no_motion` 且 `check-assets` 报错）；验证：st6–st10 全绿
- [x] 6.3 `acceptance.ps1` 的 `ValidateSet` 增加 `CP5b` 并接上场景脚本与资产校验；验证：`acceptance.ps1 -Stage CP5b` 返回 0
- [x] 6.4 回归：`-Stage CP5a`、`-Stage CP4c`、`-Stage CP4d` 仍全绿；验证：三份报告通过
- [x] 6.5 写 `docs/handover/CP5b.md`：用户结果、改动文件、命令与结果、未解决风险（含单实例假设）、回退方法；验证：五段齐全

## Workflow follow-up

- 归档前跑 `openspec validate --change add-stage-state-and-action-catalog`，再用 `/opsx:archive` 把 delta 并入 `openspec/specs/stage-state|stage-visibility/spec.md`。
- 归档提交命名示例：「待确认的时候，角色只会等」。
- CP5c（事件合同与端侧核对）依赖本变更放行后开始。

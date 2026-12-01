# 舞台动作目录（v0.1）

> 合同文件：服务端与客户端共同引用。目录之外的 `action_id` 一律视为 `no_motion`。
> 首轮只收录 L0（静态）与 L1（极轻微）；L2/L3 要等动作门（见 52 号施工设计附录 A）。

## 动作

| 动作标识 | 强度 | 触发条件 | 最大时长 | 冷却 | 禁止情境 | 引用资产 | 回退 |
|---|---|---|---|---|---|---|---|
| `static_idle` | L0 | 状态为 `baseline` | 0 | 0 | 无 | `placeholder_static` | `placeholder_static` |
| `static_await` | L0 | 状态为 `awaiting` | 0 | 0 | 不得配合任何结论性文案 | `placeholder_static` | `placeholder_static` |
| `static_quiet` | L0 | 状态为 `quiet` | 0 | 0 | 不得有任何动作或音效 | `placeholder_static` | `placeholder_static` |
| `static_closing` | L0 | 状态为 `closing` | 0 | 0 | 不得告别、不得倒计时 | `placeholder_static` | `placeholder_static` |
| `nod_ack` | L1 | 用户提问已答复且事实为 `confirmed` | 800 | 4000 | 待确认、冲突、更正期间；安静/低动态/隐藏 | `placeholder_compact` | `static_idle` |
| `glance_info` | L1 | 新的事实确认，且用户正在本场 | 600 | 6000 | 同上；用户正在输入时 | `placeholder_compact` | `static_idle` |

## 规则

1. 同一 `fact_snapshot_version + action_id` 只执行一次；重复投递不再播放。
2. 同类动作在冷却窗口内不重复；冷却只抑制动作，不影响文字与状态。
3. 用户打断（停止、安静、隐藏、低动态、结束）后，本场收缩同类动作。
4. 动作只能辅助已获准的状态，不得代替文字说明、不得表示比赛结果。
5. 目录引用的资产必须存在于 `packages/assets/ledger.json`，且带 `fallback_asset`。

## 附录：L2 动作草稿（未启用）

> 以下内容**不在动作目录内**，不得被服务端或客户端引用。动作门（52 号施工设计附录 A G-2）
> 未开，任何 L2 动作都不可用；本附录只记录"如果开门，需要先定哪些东西"。

- **候选：`reaction_light_confirmed`（轻量庆祝）**
  - 触发：事实已确认且属于本场关键回合；用户允许反应；距上次反应超过冷却
  - 上限：单次 ≤1800ms，只允许一次，不得连播
  - 冷却：同场 60 秒
  - 禁止：待确认/冲突/更正期间；安静、仅文字、低动态、隐藏；共享显示
  - 回退：`static_idle`；资产缺失即 `no_motion`，不得换用更强素材
  - 开门前置：触发清单定稿、时长与冷却实测、一次受控演练、用户研究结论、风险评审
- **候选：`focus_lean_in`（轻微前倾）**
  - 触发：用户正在阅读长解释且无高风险事件
  - 上限：单次 ≤900ms
  - 冷却：同场 30 秒
  - 禁止：用户输入中；待确认期间
  - 回退：`static_idle`

两条都尚未登记资产，也尚未进入 `catalog.go`。要启用时，先过动作门，再把它们移入上面的目录表并同步代码。

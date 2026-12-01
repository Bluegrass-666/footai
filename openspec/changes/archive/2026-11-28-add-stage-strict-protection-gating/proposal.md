# Proposal

## Why

52 号 §1.4 第 3 条与 §11.3 第 3 条要求"用户切换严格保护后旧动作不再出现"和"用户观察场景不产生视觉泄露"，但 CP5b 的状态推导只读了安静、仅文字、低动态、可见性与结束，**没有读防剧透档位，也没有读用户观察**。现在的后果是：用户把防剧透切到严格保护，舞台状态不变；用户说"我看到了"，舞台也不会进入用户回合态。这两条在施工设计里都写成了硬门，代码没接上。

## What Changes

- **严格保护接入舞台推导**：`spoiler_mode=strict` 时状态 MUST 为 `quiet`（与安静同级），不产生任何自动动作。
- **用户观察接入舞台推导**：用户在本场刚说过"看到什么"（最近一次显式观察在窗口内）时，状态 MUST 为 `user_turn`，不插入比赛式大动作，也不把观察升为事实。
- 推导优先级明确为：结束 → 严格保护 → 安静/仅文字/低动态/隐藏 → 用户观察或输入 → 待确认/冲突/未知 → 基线。
- 补两条场景断言（严格保护 → `quiet`；用户观察 → `user_turn`），并把这两条写进 V1–V10 的补充说明。
- 不动动作目录、计划、降级与资产逻辑。

## Capabilities

### New Capabilities

（无。）

### Modified Capabilities

- `stage-state`: 「表演状态 MUST 只由已获准输入推导」的输入清单补上防剧透档位与用户观察，并给出各自的状态映射。

## Impact

- **服务**：`services/director/internal/stage`（`Control` 增 `SpoilerStrict` 与 `UserObserved`；`store` 读 `spoiler_mode`；`http` 用既有 `source.LatestObservationAt` 判断观察窗口）。
- **门禁**：`stage-scenario.ps1` 增 `st21`、`st22`；`acceptance.ps1` 的 `CP5b` 段自动覆盖（同一脚本）。
- **用户端**：无改动。
- **不影响**：动作目录、表演计划、降级层级、资产台账、事实账本。

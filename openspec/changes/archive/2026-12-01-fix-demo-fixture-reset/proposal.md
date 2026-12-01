# Proposal

## Why

`demo-001` 的快照与账本会在运行之间保留：任何一次发布事实的场景跑完后，快照就从 `waiting` 变成 `confirmed`。而 `scenario-observation-isolation.ps1` 与 `scenario-fact-correction.ps1` 直接假定它仍是 `waiting`，于是第二次运行必失败——D7 因此不可重复，且失败原因与本次被测行为无关。这不是产品缺陷，是验收夹具没有自重置。

## What Changes

- 在 `scripts/lib-schedule-scenario.ps1` 新增 `Reset-DemoMatchToWaiting`：按内部场次标识 `demo-001` 清理冲突成员、冲突簇、事实账本与快照，再写入一条 `waiting` 快照，恢复迁移 `0002` 的种子状态；**不依赖** `fact_source_refs`（新库可能尚未刷新来源）。
- 两个场景脚本在启动服务前调用该重置：
  - `scripts/scenario-observation-isolation.ps1`
  - `scripts/scenario-fact-correction.ps1`
- 重置只在 `APP_ENV` 为空或 `local` 时执行；其它环境直接退出 2，避免误清非本机数据。
- 在 `stage-acceptance` 增加一条要求：依赖固定合成场次的场景 MUST 在启动前恢复该场次的已知初始状态，MUST NOT 依赖上一次运行的残留。
- **不改**任何服务代码、迁移、契约或 `FEATURE_*` 默认值；不调整评测用例（`CTRL-TEXT-001` 属另一单）。

## Capabilities

### New Capabilities

无。

### Modified Capabilities

- `stage-acceptance`: 新增"场景 MUST 自行重置合成夹具并保持可重复"的要求与场景。

## Impact

- `scripts/lib-schedule-scenario.ps1`：新增一个重置函数。
- `scripts/scenario-observation-isolation.ps1`、`scripts/scenario-fact-correction.ps1`：引入共享库并在启动前调用重置。
- 不影响 `demo-001` 以外的场次；不影响用户端、事实服务行为或任何接口。
- D7 仍会被 `run-evals` 的 `CTRL-TEXT-001` 阻断，直到另一单修好评测用例；本单只保证前两项失败消失且重复运行一致。

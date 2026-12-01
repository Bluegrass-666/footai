# Proposal

## Why

58 号 §6 定义了三道安全门禁 `SEC1`（身份与授权）、`SEC2`（日志与信号）、`DR1`（故障演练），但 `acceptance.ps1` 里一个都没有：安全断言散在 D/OC/RT 各阶段，日志检查只能手动跑，`drill-safety-reverse.ps1` 至今没有接线。演练侧同样缺一张登记表：十二个 DR 场景哪些可执行、哪些靠其它阶段覆盖、哪些只能人工演练，没有一处能回答。

## What Changes

- `scripts/acceptance.ps1` 增加三个阶段码，与既有阶段同构：
  - **SEC1**：gateway store、facts operator、gateway handler 单测；`scenario-ops-unauthorized`、`scenario-observation-isolation`、`scenario-session-binding`；
  - **SEC2**：`gokit/logging`、`gokit/httpx` 单测；`scripts/check-log-fields.ps1`；
  - **DR1**：`scripts/drill-safety-reverse.ps1`；内置登记完整性检查。
- 新建 `operations/drills/`：`README.md` 放登记模板与 DR-01…DR-12 状态表；DR-04/08/10 各一份人工演练记录；DR-09 记为"不适用"并写明理由。
- DR1 只跑**演练专用脚本**；已由 D7/OC/RT 等阶段覆盖的 DR 在登记表标"已覆盖"，不重复跑。
- 不新增指标、不改契约、不改服务行为；无 `FEATURE_*` 变化。

## Capabilities

### New Capabilities

- `security-drill-gates`: SEC1/SEC2/DR1 的组成、演练登记状态、可执行与人工分列、未验证语义。

### Modified Capabilities

无。

## Impact

- `scripts/acceptance.ps1`：`ValidateSet` 与三组检查。
- `operations/drills/`（新建）：登记表与四份记录。
- `docs/handover/W7.md`：门禁组成、覆盖来源与回退。
- 不改服务、迁移、契约或指标口径。

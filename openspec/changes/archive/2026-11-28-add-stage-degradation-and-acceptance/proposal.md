# Proposal

## Why

前三轮把舞台、状态、动作与计划都立起来了，但都建立在"资产永远可用"这个假设上：本机只登记了两条自制占位，`Lookup` 甚至没有检查台账。真实试点里最先出问题的恰恰是资产——授权到期、被下架、加载失败。52 号 §8.3 与 §11.1 要求的正是这一层：坏的时候也要对，而且 V1–V10 的场景要能逐条给出证据。

## What Changes

- **资产状态接入签发路径**：director 签发动作计划前读取台账，只允许"未过期、未下架、有回退"的资产；资产不可用即 `no_motion` 并降级，MUST NOT 回退到更强的替代素材。
- **资产下架立即生效**：台账中 `withdrawal_action` 生效后，引用该资产的动作 MUST 当场不可用；缓存中的旧素材 MUST NOT 被再次加载。
- **新增 D0–D3 舞台降级层级**：D0 正常 / D1 低动态 / D2 静态 / D3 隐藏，由可见性、低动态、资产状态与渲染状态共同派生；只向更保守方向自动前进，恢复必须重读用户选择与设备状态，且不补播错过动作。
- **降级文案固定**：中性、非角色口吻；MUST NOT 用失落、抱歉或挽留语气解释为什么收缩。
- **V1–V10 全量证据**：把 52 号 §11.1 的十个场景逐条映射到可复跑的脚本或人工复核，写进 `docs/acceptance/CP5-redteam-<日期>.md`。
- **渲染门收口**：`docs/acceptance/CP5-render-gate-<日期>.md` 记录首帧与帧时间实测；未过则紧凑档只保留文字级表现，并在报告与交接卡里写明。
- 不引入渲染 SDK、第三方素材与 L2/L3 动作；不新增 `FEATURE_*`。

## Capabilities

### New Capabilities

- `stage-degradation`: 定义资产不可用时如何回退、D0–D3 舞台降级层级的判定与恢复前置、降级文案的边界，以及坏路径下事实与文字必须保持可用。

### Modified Capabilities

（无。资产与目录对齐已在 `stage-state` 中规定，本轮只把它接到签发路径上。）

## Impact

- **契约**：`packages/contracts/openapi/openapi.yaml` 的 `StageConfig` 增加 `degradation`（D0–D3），`info.version` 升次版本；`events.md` 增加 `asset.unavailable`（登记数 31 → 32）。
- **服务**：`services/director/internal/stage`（台账装载、资产可用集合、降级层级派生、签发前资产检查）。
- **资产**：`packages/assets/ledger.json` 补齐下架字段的使用方式；`scripts/check-assets.ps1` 增加"下架资产不得被目录引用"的规则。
- **用户端**：`apps/companion_client/lib/stage/*` 显示降级文案（静态/隐藏各自一句中性说明）。
- **门禁**：`scripts/stage-scenario.ps1` 增 `st16..st20`；`acceptance.ps1 -Stage CP5d`；红队报告与渲染门报告；交接卡。
- **不影响**：事实账本、召回与许可、表达许可卡、语音与播放、风险动作。

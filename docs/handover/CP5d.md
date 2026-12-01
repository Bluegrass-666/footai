# CP5d 交接卡：资产回退、舞台降级与 52 号收口

> 阶段：CP5d（52 号施工设计 §5「CP5d 台账、降级与场景验收」）
> 变更：`openspec/changes/add-stage-degradation-and-acceptance/`
> 日期：2026-11-28

## 1. 用户结果

- 素材过期或被下架时，相关动作当场不可用，舞台退到静态；用户看到的是一句"角色画面暂不可用，本场使用静态呈现"，不是角色的道歉。
- 舞台有四级降级：D0 正常 / D1 低动态 / D2 静态 / D3 隐藏，只向更保守方向自动走。
- 完全隐藏时，查看状态、提问、静音、结束、反馈、调整可见性六项全部可用。
- V1–V10 十个场景逐条有证据；渲染门报告写明"未测"及其影响。

## 2. 改动文件

| 层 | 文件 | 说明 |
|---|---|---|
| 合同 | `packages/contracts/openapi/openapi.yaml` | 1.16.0；`StageConfig` 增 `degradation`（D0–D3） |
| 合同 | `packages/contracts/events/events.md` | 新增 `asset.unavailable`（登记数 31 → 32） |
| 合同 | `packages/contracts/domain/glossary.md` | 新增「舞台降级」，共 54 条 |
| 服务 | `services/director/internal/stage/ledger.go`（+测试） | 台账装载与可用集合（过期、下架） |
| 服务 | `services/director/internal/stage/degrade.go`（+测试） | `DegradeStage` 纯函数与中性文案 |
| 服务 | `services/director/internal/stage/{http,store}.go` | 签发前按可用资产过滤、GET 返回降级、`asset.unavailable` 日志、**按请求重读台账** |
| 资产 | `packages/assets/ledger.json`、`scripts/check-assets.ps1` | 补 `withdrawn_at`；新增"目录不得引用已下架资产" |
| 用户端 | `apps/companion_client/lib/stage/*` | 降级文案；D3 不渲染角色 |
| 门禁 | `scripts/stage-scenario.ps1`（st16–st20）、`acceptance.ps1` | CP5d 阶段 |
| 证据 | `docs/acceptance/CP5-redteam-20261128.md`、`docs/acceptance/CP5-render-gate-20261128.md` | V1–V10 映射与渲染门结论 |

## 3. 命令与结果

```powershell
go build ./services/director/...              # 通过
go vet   ./services/director/...              # 通过
go test  ./services/director/internal/stage/  # 通过（台账、降级、文案新增用例）
pwsh scripts/check-contracts.ps1              # 通过 21 / 失败 0（契约 1.16.0，32 事件、34 术语）
pwsh scripts/check-assets.ps1                 # 通过 8 / 失败 0
pwsh scripts/stage-scenario.ps1 -Case all     # 通过 38 / 失败 0（st1–st20）
pwsh scripts/acceptance.ps1 -Stage CP5d -ProductDocsRoot product/docs   # 通过 5 / 失败 0
回归：CP5a / CP5b / CP5c                       # 退出码全 0
cd apps/companion_client; flutter test test/stage_controller_test.dart  # 14/14 通过
```

## 4. 未解决风险

1. **渲染门未测**（`CP5-render-gate-20261128.md`）：本轮没有真渲染路径，门无法执行。结论是紧凑档只保留文字级表现；真渲染接入时必须先过门。
2. **台账按请求重读**：文件小，代价可接受；但如果将来台账变成远程配置，需要缓存与失效策略。这是刻意的取舍——下架必须当场生效。
3. **降级只覆盖"资产/可见性/低动态/渲染失败"四类信号**：网络慢、内存压力没有单独探测，实际会被端侧的 `degraded` 回执间接覆盖，但没有服务端指标。
4. **V5/V9 两条按"无口型"改写**，与 52 号原文措辞不同；改写在红队报告 §2 逐条注明。
5. **V7 的人工门（低性能设备）没有执行**：与渲染门同一原因——没有可测的渲染路径。
6. **`check-assets.ps1` 不校验 `withdrawn_at` 的格式**：只判断非空。属于小瑕疵，在下一次资产变更时补。

## 5. 迁移与回退

- 无迁移、无新表：台账是仓库文件，降级是派生值。
- **回退方法**：`STAGE_ASSET_LEDGER` 指向空台账即回到"所有动作不可用、舞台常量 D2"的最保守状态；或直接移除台账装载回到 CP5c 行为。客户端文案可单独回退。

## 6. 52 号收口

四轮全部落地：

| 轮次 | 交付 |
|---|---|
| CP5a | 三档可见性、会话边界收敛、占位组件 |
| CP5b | 六态状态机、L0/L1 动作目录、去重冷却、资产台账首版 |
| CP5c | 表演计划、时效与取消、端侧八项核对 |
| CP5d | 资产回退、D0–D3 降级、V1–V10 证据、渲染门结论 |

仍待决的三项（都在 52 号施工设计附录 A 的单列里，不属于四轮范围）。**2026-11-28 已决定三门全部保持关闭**：

- **渲染门**：不接渲染，52 停在"链完整、表现为文字级"；紧凑档不做动画。开门前必须先在目标设备实测首帧与帧时间。
- **动作门**：L2 保持关闭；`packages/contracts/stage/actions.md` 附录留了两条草稿（触发、时长、冷却、回退、开门前置），但**不在目录内、代码不引用**。
- **授权门**：继续只用自制占位资产；`check-assets.ps1` 会用"只含自制"这条规则阻断第三方素材。

三门卡住的是外部输入（渲染方案、演练授权、素材授权），不是工程欠账。

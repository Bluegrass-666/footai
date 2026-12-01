# CP5b 交接卡：表演状态与动作目录

> 阶段：CP5b（52 号施工设计 §5「CP5b 状态与动作目录」）
> 变更：`openspec/changes/add-stage-state-and-action-catalog/`
> 日期：2026-11-28

## 1. 用户结果

- 待确认或冲突时，角色只显示"正在核对，先等一等"，不会出现任何动作或结论性表现。
- 已确认且用户允许时，紧凑档可以有一次很轻的动作（本轮表现为状态文字变化），随后回到基线；同一场比赛结果只演一次。
- 用户隐藏角色后，本场同类动作不再触发——即使再把紧凑档打开。
- 目录里每个动作都对应台账里一条自制占位资产；资产缺失或过期时该动作直接不可用，不会换成更强的替代。

## 2. 改动文件

| 层 | 文件 | 说明 |
|---|---|---|
| 合同 | `packages/contracts/stage/actions.md`（新建） | 动作目录：6 条（4 条 L0、2 条 L1），含触发、时长、冷却、禁止情境、资产与回退 |
| 合同 | `packages/contracts/openapi/openapi.yaml` | 1.14.0；`StageConfig` 增 `state`；新增 `POST /v1/watch-sessions/{id}/stage/actions`、`StageActionRequest` / `StageActionDecision` |
| 合同 | `packages/contracts/domain/glossary.md` | 新增「表演状态」「动作目录」，共 51 条 |
| 服务 | `services/director/internal/stage/{state,catalog,runtime}.go`（+三个测试） | 状态推导纯函数、目录装载与校验、内存去重与冷却 |
| 服务 | `services/director/internal/stage/{store,http}.go` | 会话条件扩展（安静/仅文字/低动态/比赛）；GET 带状态；动作请求端点；隐藏即收缩 |
| 服务 | `services/director/cmd/director/main.go` | 挂载 Runtime 与 facts 只读来源 |
| 资产 | `packages/assets/ledger.json`（新建）、`scripts/check-assets.ps1`（新建） | 占位资产台账与七项校验 |
| 用户端 | `apps/companion_client/lib/stage/{stage_models,stage_placeholder}.dart` | 状态文字（等待/安静/收束/在听/简化），不引入动画库 |
| 门禁 | `scripts/stage-scenario.ps1`（st6–st10）、`scripts/acceptance.ps1` | CP5b 阶段：场景 + 台账校验 |

## 3. 命令与结果

```powershell
go build ./services/director/...              # 通过
go vet   ./services/director/...              # 通过
go test  ./services/director/internal/stage/  # 通过（状态、目录、运行期三组用例）
pwsh scripts/check-contracts.ps1              # 通过 21 / 失败 0（契约 1.14.0）
pwsh scripts/check-assets.ps1                 # 通过 7 / 失败 0
pwsh scripts/stage-scenario.ps1 -Case all     # 通过 21 / 失败 0（st1–st10）
pwsh scripts/acceptance.ps1 -Stage CP5b -ProductDocsRoot product/docs   # 通过 5 / 失败 0
回归：CP5a / CP4c / CP4d                       # 退出码全 0
cd apps/companion_client; flutter analyze     # No issues found
cd apps/companion_client; flutter test test/stage_controller_test.dart  # 6/6 通过
```

## 4. 未解决风险

1. **去重与冷却只在内存。** director 重启后同一事实版本可以再演一次（这是刻意的：重启不补播，重来一次比丢了好）。多实例部署需要粘性会话或落库，MVP 单实例假设写在这里。
2. **`reaction` 与 `focus` 状态在规格里存在但不可达。** 动作门（L2）未开时任何输入都不会推导出它们，单测有穷举断言钉住；接 L2 时要先过动作门。
3. **状态依赖 facts 的快照接口。** 取不到快照时按"未知"处理——停在等待（`awaiting`），不会演。副作用：facts 不可用时舞台永远处于等待态，看起来像"卡住"，这是设计选择。
4. **动作的实际表现只有文字变化。** 本轮没有渲染 SDK，L1 动作在界面上只体现为状态文字；渲染门未过之前不会出现真正的连续动作。
5. **台账首版只有两条自制占位资产。** 授权门未开，任何第三方素材都不能进入；`check-assets.ps1` 会用"只含自制资产"这条规则阻断。
6. **st7 的"已确认"是场景构造的**：脚本往账本插一条 confirmed 条目并同步快照缓存。真实链路（候选 → 确认 → 投影）由 F1–F5 的场景覆盖。

## 5. 迁移与回退

- 无迁移、无新表：动作与状态都在 director 内存与既有 `stage_config` 上。
- **回退方法**：把 `handleAction` 的准入改成一律 `no_motion`（或客户端不请求动作）即回到 CP5a 的纯可见性行为；目录与台账文件保留不影响。

## 6. 下一阶段阻塞项

- CP5c 需要把这次的动作请求升级成带时效与取消的表演计划，并在端侧做八项资格核对。
- 渲染门（`docs/acceptance/CP5-render-gate-<日期>.md`）仍未开；未过则紧凑档只能停在文字级表现。

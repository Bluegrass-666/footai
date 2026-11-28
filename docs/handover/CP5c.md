# CP5c 交接卡：表演计划与端侧核对

> 阶段：CP5c（52 号施工设计 §5「CP5c 事件合同与端侧核对」）
> 变更：`openspec/changes/add-presentation-event-contract/`
> 日期：2026-11-28

## 1. 用户结果

- 动作不再由页面直接播放：服务端签发一份带时效、带版本的**表演计划**，客户端拿到后逐条核对，才决定演不演。
- 旧计划晚到、取消先到、重复抵达、事实在播放中更正、切低动态——五种情况都收敛到"不演"或"立即停"，不会先演出来再补解释。
- 取消一份计划后，同一计划永久失效，再取到也不播。
- 回执只报结果码与版本，服务端不据此推断用户偏好。

## 2. 改动文件

| 层 | 文件 | 说明 |
|---|---|---|
| 合同 | `packages/contracts/openapi/openapi.yaml` | 1.15.0；计划读取 / 取消 / 回执三条路径、`PresentationPlan` / `PresentationReceipt`；动作请求响应带 `plan` |
| 合同 | `packages/contracts/events/events.md` | 新增 `presentation.plan`、`presentation.cancel`（登记数 29 → 31） |
| 合同 | `packages/contracts/domain/glossary.md` | 新增「表演计划」「呈现资格」，共 53 条 |
| 服务 | `services/director/internal/stage/plan.go`（+测试） | 计划结构与签发、`CheckEligibility` 八项纯函数 |
| 服务 | `services/director/internal/stage/runtime.go` | 当前计划、取消集合（永久生效） |
| 服务 | `services/director/internal/stage/{http,store,state}.go` | 三条新路由、控制版本贯通、签发前自查 |
| 用户端 | `apps/companion_client/lib/stage/stage_controller.dart` | `submitPlan` / `cancelPresentation` / 回执；八项核对在本地再跑一次 |
| 用户端 | `apps/companion_client/test/stage_controller_test.dart` | 新增 8 条计划用例（共 14 条） |
| 门禁 | `scripts/stage-scenario.ps1`（st11–st15）、`scripts/acceptance.ps1` | CP5c 阶段 |

## 3. 命令与结果

```powershell
go build ./services/director/...              # 通过
go vet   ./services/director/...              # 通过
go test  ./services/director/internal/stage/  # 通过（计划与八项核对新增用例）
pwsh scripts/check-contracts.ps1              # 通过 21 / 失败 0（契约 1.15.0，31 事件、33 术语）
pwsh scripts/stage-scenario.ps1 -Case all     # 通过 28 / 失败 0（st1–st15）
pwsh scripts/acceptance.ps1 -Stage CP5c -ProductDocsRoot product/docs   # 通过 4 / 失败 0
回归：CP5a / CP5b / CP4c                       # 退出码全 0
cd apps/companion_client; flutter test test/stage_controller_test.dart  # 14/14 通过
```

## 4. 未解决风险

1. **计划驻内存，多实例需粘性会话**（与 CP5b 同一假设）。director 重启后当前计划消失，客户端下次拉取得到 null——宁可不播。
2. **回执只进日志，不可查询**。排障要翻日志；若将来需要"为什么这次没演"的统计，得单独做聚合，不能塞进 `risk_events`。
3. **st15 的"资产未就绪"是单元断言**：端侧核对函数覆盖 `asset_unavailable`，但没有端到端演练"资产缺失时计划被拒"。服务端目前不看台账（`Lookup` 传 nil），这一点在 CP5d 接台账后补。
4. **服务端签发前的自查用了硬编码 `AssetsReady: true` 与 `LowMotion: false`**：签发侧只看可见性、控制版本与状态，低动态与资产留给端侧。这是刻意的分工，但意味着"服务端签了"不等于"一定能播"——规格已写明。
5. **取消的本地优先只在客户端**：服务端收到取消失败时，客户端已停；服务端状态可能残留到过期，不影响用户观感。

## 5. 迁移与回退

- 无迁移、无新表：计划与取消集合都在 director 内存。
- **回退方法**：客户端不调用 `submitPlan` 即回到 CP5b 的一问一答；服务端三条新路径保留不影响既有行为。

## 6. 下一阶段阻塞项

- CP5d 要把服务端的资产检查接到台账（`Lookup` 传真实可用资产集合），并做降级演练与 V1–V10 全量证据。
- 渲染门仍未开；紧凑档当前的表现仍止于状态文字。

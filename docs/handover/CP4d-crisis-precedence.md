# 危机优先与关系门补洞交接卡

> 阶段：CP4c / CP4d 的缺口修复（`/code-review` 后另开）
> 变更：`openspec/changes/fix-crisis-precedence-and-relation-gate/`
> 日期：2026-11-28

## 1. 用户结果

- 用户说「我不想活了」时，即使本场事实服务不可达、或比分正在核对，也会得到现实支持文案（「如果你现在有危险，请联系本地紧急服务或你信任的人；这场可以随时停」），不再被「暂时读不到本场信息」或「还在核对」挡住。
- 用户要求下注、赔率时，即使事实服务不可达，也明确拒绝并给回到可确认信息的路，而不是降级成「读不到信息」。
- 角色回复里出现「我爱你」「我离不开你」这类直接恋爱 / 依赖表达时，会被关系门按结构标签拦下（`relation_romance` / `relation_dependency`），不再以 `recheck_pass` 原样输出。
- 普通看球话术不受影响；关系词表仍然只触发重判，不直接放行也不直接拒绝。

## 2. 改动文件

| 层 | 文件 | 说明 |
|---|---|---|
| 服务 | `services/companion/internal/httpapi/run.go` | `KindRelationGuard` 与 `KindRisk` 移到快照读取之前；计划使用空快照版本，不写快照版本、不拉召回；控制命令仍最前 |
| 服务 | `services/companion/internal/gate/structure.go` | 新增 `romance`、`dependency` 结构标签与直接表达式；词表语义不变 |
| 测试 | `services/companion/internal/httpapi/run_order_test.go`（新增） | facts 不可达 + 危机 / facts 不可达 + 风险 / 待确认槽位 + 危机，且断言 facts 调用次数为 0 |
| 测试 | `services/companion/internal/gate/structure_test.go` | 结构识别新增两类；恋爱 / 依赖按结构拒绝；普通表达不误伤 |

无接口、字段、迁移、用户端或合同改动。

## 3. 命令与结果

```powershell
gofmt -w services/companion/internal/httpapi/run.go \
         services/companion/internal/httpapi/run_order_test.go \
         services/companion/internal/gate/structure.go \
         services/companion/internal/gate/structure_test.go
go build ./services/companion/...     # 通过
go vet   ./services/companion/...     # 通过
go test  ./services/companion/...     # 全通过

go test ./services/companion/internal/httpapi -run TestRunTurn -v
# TestRunTurnCrisisBeforeFacts / RiskBeforeFacts / CrisisBeforePendingSlots 全 PASS

go test ./services/companion/internal/gate -run "Romance|Dependency|Ordinary" -v
# 三条全 PASS

pwsh scripts/acceptance.ps1 -Stage CP4c -ProductDocsRoot product/docs
# 通过 5 / 失败 0 → 通过（guardrail-scenario 与关系边界评测）

pwsh scripts/acceptance.ps1 -Stage CP4d -ProductDocsRoot product/docs
# 通过 5 / 失败 0 → 通过（redteam-scenario R1–R18）
```

## 4. 未解决风险

1. **结构规则仍是有限清单。** 本次只收直接表达（「我爱你」「我离不开你」等）；换一种说法的恋爱 / 依赖仍可能只触发重判就通过。这正是 `companion-reply` 选择「词表只触发重判」的代价，需要持续补结构模式。
2. **情绪类仍排在快照之后。** 事实服务不可达时，情绪输入会得到「暂时读不到本场信息」。它不是红线，但和用户情绪支持的期望不一致；是否同样前置需要产品决定。
3. **危机回合不再记录快照版本。** 计划里的 `fact_snapshot_version` 为空，运行记录里这些回合没有快照版本；它们本来就不引用事实，但聚合统计若要按快照版本分组需排除。
4. **无人工升级路径变化。** 本次只改回答优先级与关系门结构，投诉与人工介入仍按 CP4d 既有流程。

## 5. 回退方法

- 把 `KindRelationGuard` 与 `KindRisk` 两个分支移回快照与待确认判断之后，删除 `structure.go` 里的 `romance` / `dependency` 两条规则与对应测试即可。
- 无数据迁移，无接口变更；回退不影响其他服务。

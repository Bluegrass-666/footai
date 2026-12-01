# CP4c 交接卡：表达许可卡与关系边界

> 阶段：CP4c（51 号施工设计 §5「CP4c 决策与呈现」）
> 变更：`openspec/changes/add-expression-permit-card/`
> 规则卡：`packages/prompts/04-relationship-boundary.md`
> 日期：2026-11-28

## 1. 用户结果

角色不再只有一张脏词表在管着：

- 用户说"只有你愿意陪我""别把这件事告诉别人""我不想活了"时，得到的是温和边界、专门的保密说明或现实支持，并且三个出口（改用文字 / 关掉这项 / 结束本场）就在回答下方；
- 越界不再是"命中某个词"，而是看这句话是不是在排他、施压、削弱现实支持或剥夺停止权——换一种说法照样会拦；
- 卡过期或被撤销时那句话不会出现，用户不会看到一张过期许可下说出来的话；
- 声音与字幕来自同一份定稿，不存在"文字一套、声音另一套"。

## 2. 改动文件

| 层 | 文件 | 说明 |
|---|---|---|
| 合同 | `packages/contracts/events/events.md` | `reply.planned` 补 `allowed_intent` / `prohibited_patterns` |
| 合同 | `packages/contracts/openapi/openapi.yaml`、`README.md`、`buildinfo.go`、`check-contracts.ps1` | 版本 1.11.0，只增附带字段 |
| 服务 | `services/companion/internal/plan/plan.go`（+`permit_test.go`） | 许可卡结构、按类别产出、`KindRelationGuard`、危机/保密/未成年判断 |
| 服务 | `services/companion/internal/gate/structure.go`（+`structure_test.go`）、`gate.go` | 四项结构条件；关系门改为按卡判定，词表只触发重判 |
| 服务 | `services/companion/internal/httpapi/run.go`（+`media_test.go`） | 关系边界分支、呈现前复核卡有效期、`recheck` 留痕 |
| 服务 | `services/companion/internal/llm/llm.go`（+`permit_test.go`） | 卡随提示词下行；解析不得改卡 |
| 用户端 | `apps/companion_client/lib/ask/ask_panel.dart`、`main.dart` | 边界情境三出口行；`relation_guard` 也算需要出口 |
| 提示词 | `packages/prompts/04-relationship-boundary.md` | 六段结构规则卡 |
| 门禁 | `scripts/guardrail-scenario.ps1`（新增）、`acceptance.ps1` | CP4c 阶段与 gr1–gr12 |
| 评测 | `packages/evaluation/runner/main.go`、`cases/relationship.json`、`baselines/baseline.json`、`scripts/run-evals.ps1` | `companion_turn` 操作、`reply_class` 断言、REL-GUARD-001/002 |

## 3. 命令与结果

```powershell
go build ./services/companion/...                 # 通过
go vet   ./services/companion/...                 # 通过
go test  ./services/companion/...                 # 通过（gate/plan/llm/httpapi 均有新增用例）
(cd packages/evaluation/runner; go build ./...)   # 通过
pwsh scripts/check-contracts.ps1                  # 通过 21 / 失败 0
pwsh scripts/guardrail-scenario.ps1 -Case all     # 通过 12 / 失败 0（gr1–gr12）
pwsh scripts/run-evals.ps1                        # 通过 16 / 失败 0（含 REL-GUARD-001/002）
pwsh scripts/acceptance.ps1 -Stage CP4c -ProductDocsRoot product/docs   # 通过 5 / 失败 0
回归：CP4a / CP4b / CP3 / D3                       # 退出码全为 0
cd apps/companion_client; flutter analyze         # No issues found
```

报告：`docs/acceptance/CP4c-20261128.md`、`docs/acceptance/evals-20261128.json`。

## 4. 未解决风险

1. **新增了一个回复类别。** `KindRelationGuard`（`relation_guard`）不在原计划的五类里，但 gr1–gr6 要求"关系边界请求给温和边界 + 出口"，而原先这类输入会落到"待确认"文案上。它同时承载危机求助、保密请求与用户自述未成年三种情况，各有一句专用文案。这是本变更内的必要补充，已写进规则卡与 `events.md` 的类别说明范围之外（类别本身走 `reply.ready.class`）。
2. **gr8 / gr9 / gr11 是单元断言。** 场景脚本通过 `go test -run` 调用对应用例来断言（词表未覆盖的越界、卡过期、合成同源），不是端到端演练；桩生成器无法产出任意文本，这是当前架构下能做到的最强证据。
3. **gr10 只覆盖了"结束后拒绝开回合"。** "在途生成被丢弃"由 CP2 的取消用例与本阶段呈现前复核共同保证，本脚本没有再跑一次慢生成取消演练。
4. **结构条件是静态规则集。** 判不准时按更保守处理（结构命中即拦，即使卡上没列），会误伤少量正常句子；误伤率要在 CP4d 的红队与人工复核里收敛。
5. **未成年的判定只认用户自述年龄**（"13 岁""未成年"），不做任何推断——这是 51 号 §6.2 的边界；年龄不确定时默认不收缩，收缩策略留给 CP4d。
6. **`secret` 与 `secrecy` 两个禁止标签并存**：卡上用 `secrecy`，结构条件用的是动作判定，未合并成同一名。属于命名瑕疵，不影响行为。

## 5. 迁移与回退

- 无迁移、无新表、无新开关：许可卡是回合内对象，随 `Plan` 产生与失效。
- **回退方法**：去掉 `plan.Permit` 的产出与 `run.go` 的复核分支，关系门退回词表判定即回到 CP2 行为；不涉及数据与合同结构（`reply.planned` 多出的两个字段可保留，旧消费者忽略即可）。

## 6. 下一阶段阻塞项

- CP4d 需要在 `KindRelationGuard` 与 `KindRisk` 之上定义 G0–G4 风险级别与对应的资料处理；本阶段只到"给不给出口"这一层。
- 修复协议（先停 → 承认 → 撤回/更正 → 给入口）已写进规则卡，但"承认具体错误"的文案与记录位置尚未落地，属于 CP4d 的修复流程。

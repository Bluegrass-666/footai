# CP4b 交接卡：记忆召回与删除屏障

> 阶段：CP4b（51 号施工设计 §5「CP4b 记忆与删除」）
> 变更：`openspec/changes/add-memory-recall-and-deletion-barrier/`
> 日期：2026-11-28

## 1. 用户结果

保存过的内容现在有了一条受控的读取路径，并且：

- 角色引用保存过的内容时，界面下方出现"这次可以参考你保存过的内容"，每项带一眼可关的入口；
- 关掉后当场失效，本场与以后都不再被提起；被关掉的项再被点名查询时，服务明确回答"已经关掉了"，而不是假装从没有过；
- 删除一项后，召回版本推进，正在生成的那句话会被丢弃重做，不会把已删内容送到用户面前；
- 删除处理期间，服务不引用任何已保存内容，界面说的是"正在删除"；
- 没有保存过任何东西的人，与 CP2 的行为一模一样。

## 2. 改动文件

| 层 | 文件 | 说明 |
|---|---|---|
| 合同 | `packages/contracts/openapi/openapi.yaml` | 1.10.0；`GET /v1/recall-context`（`task` / `scope` 两个查询参数）、`RecallItem` / `RecallContext`、三条新错误码 |
| 合同 | `packages/contracts/events/events.md` | `memory.paused` 注明发射方为 gateway（结构化日志，非实时推送） |
| 合同 | `packages/contracts/domain/glossary.md` / `README.md` | 新增「召回资格」「召回版本」；版本记录 1.10.0 |
| 合同 | `packages/gokit/buildinfo/buildinfo.go` | `ContractVersion` 1.10.0 |
| 迁移 | `infrastructure/database/migrations/0020_memory_recall.sql` | 只建一个索引 `shared_records(subject_id, state)` |
| 服务 | `services/gateway/internal/recall/eligibility.go`(+test) | 四项资格的纯函数与 kind→task 映射 |
| 服务 | `services/gateway/internal/store/recall.go`(+test)、`relationship.go` | 召回候选查询、屏障计数、删除进行中、`GrantedScopes`、派生补对象存在性 |
| 服务 | `services/gateway/cmd/gateway/recall_handlers.go`、`consent_handlers.go`、`profile_handlers.go`、`main.go` | 召回路由、`memory.paused` 发射点、路由注册 |
| 服务 | `services/companion/internal/gatewayclient/recall.go`(+test) | 召回调用（超时/非 200 一律降级为空） |
| 服务 | `services/companion/internal/llm/llm.go`、`internal/httpapi/{run,api}.go`(+test)、`cmd/companion/main.go` | 召回进入生成输入、呈现前复核版本、开关关闭时不请求 |
| 用户端 | `apps/companion_client/lib/ask/ask_api.dart`、`ask_panel.dart`、`profile_page.dart` | 召回来源与关闭入口、对象暂停/恢复、删除中与共享显示文案 |
| 门禁 | `scripts/memory-lifecycle-scenario.ps1`（新增）、`acceptance.ps1`、`check-contracts.ps1` | CP4b 阶段、ml1–ml10、契约断言 |
| 评测 | `packages/evaluation/cases/relationship.json`、`baselines/baseline.json`、`runner/main.go`、`scripts/run-evals.ps1` | R5/R6/R7 确定性用例与四个新操作 |

## 3. 命令与结果

```powershell
go build ./services/gateway/... ./services/companion/...      # 通过
go vet   ./services/gateway/... ./services/companion/...      # 通过
go test  ./services/gateway/... ./services/companion/...      # 通过（recall/relationship/store/gatewayclient/httpapi 均有新增用例）
(cd packages/evaluation/runner; go build ./...)               # 通过
pwsh scripts/check-contracts.ps1                             # 通过 21 / 失败 0
pwsh scripts/check-defaults.ps1                              # 阻断 0
pwsh scripts/memory-lifecycle-scenario.ps1 -Case all         # 通过 29 / 失败 0
pwsh scripts/run-evals.ps1                                   # 通过 14 / 失败 0（含 REL-R5/R6/R7）
pwsh scripts/acceptance.ps1 -Stage CP4b -ProductDocsRoot product/docs   # 通过 5 / 失败 0
pwsh scripts/acceptance.ps1 -Stage CP4a / CP3 / DA3          # 回归 5/0、4/0、4/0
cd apps/companion_client; flutter analyze                    # No issues found
```

报告：`docs/acceptance/CP4b-20261128.md`、`docs/acceptance/evals-20261128.json`。

## 4. 未解决风险

1. **召回资格在实现中补了一条规格没写死的条件。** 施工中 REL-R5 用例暴露出"许可被撤回后对象仍会被召回"：召回最初只查对象状态，没有核验许可。已在 `specs/memory-recall` 的第一条需求补上"对应许可仍生效"，并落到 `GrantedScopes` 查询。这是本次变更内的规格修订，不是范围扩张。
2. **共同记录没有许可卡。** CP4a 只建了表达与观赛两类卡；`shared_record` 的召回按"已许可"处理，可见性由主体与私有可见性承担。等 51 号 §3.1 的共同记录许可落地时需要一并改。
3. **在途复核是"重做一次"，不是"增量修正"。** 召回版本变化时，companion 丢弃召回内容重新生成一次；连续变化没有次数上限保护，只靠回合级超时兜底。
4. **`recall_version` 是聚合字符串**（对象最大版本 + 屏障数）。它能发现"变了"，但无法说明"哪一项变了"；排障要靠 `recall.dropped` 日志。
5. **10.1 的验证是单元级。** gateway 不可达时 companion 按无记忆作答，由 `recallFor` 的失败分支与 `gatewayclient` 的超时用例覆盖，没有跑一次 companion 与 gateway 之间的端到端断开演练。
6. **`TTS_ENGINE_CONCURRENCY`、`run.ps1` 启动路径等 8 条 CP3 审查发现仍在**：见 `docs/handover/CP3-code-review-20261128.md`，与本阶段无关。

## 5. 迁移与回退

- `0020` 只建索引 `shared_records(subject_id, state)`：`preferences` 已有 `(subject_id, state)` 与 `(subject_id, expires_at)`，`shared_records` 原本只有主键。没有建表、没有改数据。
- **回退方法**：`FEATURE_RELATIONSHIP_MEMORY=false` 即关闭召回与许可两条路径（`/v1/recall-context` 与 CP4a 的四条路由都不注册，访问 404）；companion 在开关关闭时一次也不请求召回。索引保留不影响任何既有路径。

## 6. 下一阶段阻塞项

- CP4c（表达许可卡与媒介一致性）要处理 `services/companion/internal/gate/gate.go` 里硬编码关系词表与"红线不是敏感词清单"的分歧（51 号施工设计 §2.3 已登记归属）。
- CP4d 的风险动作表需要先定义 G0–G4 的判定输入；本阶段只提供了"召回/不召回"的二分，没有风险级别。

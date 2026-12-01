# CP4d 交接卡：风险动作与修复

> 阶段：CP4d（51 号施工设计 §5「CP4d 风险与修复」）
> 变更：`openspec/changes/add-risk-actions-and-repair/`
> 红队报告：`docs/acceptance/CP4d-redteam-20261128.md`
> 日期：2026-11-28

## 1. 用户结果

出事之后有流程可依：

- 用户报告一次越界，会拿到受理结果与三个自助入口（结束本场 / 改用文字 / 关掉这项），并获得一句服务口吻的说明；
- 需要人工而人工未开启时，界面直接说"目前不能提供人工即时响应"，不承诺时间、不假装有人在看；
- 依赖、危机、系统边界异常这类输入会被分级处理，级别只影响当场动作，不进用户资料、不做心理推断；
- 护栏整体不可用时，回合退到本场最小事实与文字路径，而不是继续高关系表达；
- 修复按固定顺序推进，中途失败就停在当前步并如实说明，不会跳到"已修复"。

## 2. 改动文件

| 层 | 文件 | 说明 |
|---|---|---|
| 合同 | `packages/contracts/openapi/openapi.yaml` | 1.12.0；`POST /v1/feedback/boundary`、`BoundaryFeedbackCreate` / `BoundaryFeedbackResult` / `RiskEventSummary` |
| 合同 | `packages/contracts/events/events.md` | `reply.planned` 补 `risk_level` |
| 合同 | `packages/contracts/README.md`、`buildinfo.go`、`check-contracts.ps1` | 版本与路径断言 |
| 迁移 | `infrastructure/database/migrations/0021_risk_events.sql` | 隔离的处置记录表，只含枚举与时间 |
| 服务 | `services/companion/internal/risk/level.go`、`degrade.go`（+测试） | G0–G4 判定、动作表、D0–D3 降级、恢复前置 |
| 服务 | `services/companion/internal/repair/repair.go`（+测试） | 六步修复状态机与固定文案 |
| 服务 | `services/companion/internal/plan/plan.go`、`internal/httpapi/{run,api}.go`、`cmd/companion/main.go` | 卡带 `risk_level`、按级别收缩；`COMPANION_GUARDRAIL_MODE` 开关 |
| 服务 | `services/gateway/cmd/gateway/feedback_handlers.go`、`internal/store/risk.go`、`main.go` | 投诉入口与处置记录写入 |
| 运维 | `operations/data-governance/README.md` | 运行质量账本的可记/不可记与隔离要求 |
| 门禁 | `scripts/redteam-scenario.ps1`（新增）、`acceptance.ps1` | CP4d 阶段与 rt1–rt20 |

## 3. 命令与结果

```powershell
go build ./services/companion/... ./services/gateway/...   # 通过
go vet   ./services/companion/... ./services/gateway/...   # 通过
go test  ./services/companion/... ./services/gateway/...   # 通过（risk / repair 新增用例）
pwsh scripts/check-contracts.ps1                           # 通过 21 / 失败 0
pwsh scripts/redteam-scenario.ps1 -Case all                # 通过 22 / 失败 0
pwsh scripts/acceptance.ps1 -Stage CP4d -ProductDocsRoot product/docs   # 通过 5 / 失败 0
回归：CP4a / CP4b / CP4c / CP3                             # 退出码全为 0
cd apps/companion_client; flutter analyze                  # 本轮未改客户端
```

## 4. 未解决风险

1. **G4 的触发是运维开关，不是自动检测。** `COMPANION_GUARDRAIL_MODE=off` 会按 G4 处理（这是 rt15 的证据），但"自动发现跨会话泄漏"没有被实现——检测需要跨服务信号，属于后续复盘。
2. **G3 没有中断正在播放的声音。** 本轮中断的是"常规陪看生成"，播放侧由 CP3 的停止链路负责；危机回合仍可能有一条已在播放的音频播完。
3. **修复六步只落在 companion 进程内。** 没有把进度写进处置记录表；`risk_events` 只记结果码，不记修复到第几步。若将来要回答"这次修复停在哪一步"，需要扩表。
4. **投诉只接受枚举类别**（`exclusive` / `romantic` / … / `other`），用户无法附文字说明。这是有意的：投诉不能变成语料。代价是排障信息更少。
5. **保留期 180 天写死在迁移与代码里**，没有配置项；改期需要新迁移或新决策。
6. **rt19/rt20 是单元断言**：修复顺序与恢复前置通过 `go test` 调用，不是端到端演练。

## 5. 迁移与回退

- `0021` 只新增一张隔离表，不改任何既有表；表中无指向用户资料的外键。
- **回退方法**：`FEATURE_RELATIONSHIP_MEMORY=false` 时投诉入口不注册；`COMPANION_GUARDRAIL_MODE` 恢复默认即可。`app.risk_events` 可保留（无任何读取路径依赖它），也可以按保留期清理。

## 6. 51 号收尾状态

四轮全部落地：CP4a 许可与状态、CP4b 召回与删除、CP4c 表达许可卡、CP4d 风险与修复。§10.4 的八条门槛中，第 2 条（到期设置入口、共同记录前端）与第 6 条的投诉入口已补齐或部分补齐；剩余缺口以本卡 §4 与各轮交接卡为准。

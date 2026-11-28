# CP5a 交接卡：舞台可见性与占位组件

> 阶段：CP5a（52 号施工设计 §5「CP5a 舞台与控制」）
> 变更：`openspec/changes/add-stage-visibility/`
> 日期：2026-11-28

## 1. 用户结果

- 房间里多了「角色画面」一栏，三档可选：不显示 / 静态 / 紧凑。切换当场生效，断网时也一样（本地先停，再上报）。
- 选"不显示"后完全看不到角色组件，事实状态、提问、静音、结束、反馈全部照旧。
- 切到共享显示时不给切换入口，服务端也拒绝舞台读取——角色和私人状态一起消失。
- 结束本场后舞台进入 `closed`，此后任何可见性写入都被拒。

## 2. 改动文件

| 层 | 文件 | 说明 |
|---|---|---|
| 合同 | `packages/contracts/openapi/openapi.yaml` | 1.13.0；`GET/PATCH /v1/watch-sessions/{id}/stage`、`StageConfig` / `StageVisibilityUpdate` |
| 合同 | `packages/contracts/events/events.md` | `stage.degraded` 补发射方（director 结构化日志） |
| 合同 | `packages/contracts/domain/glossary.md` | 新增「舞台可见性」「占位资产」，共 49 条 |
| 服务 | `services/director/internal/stage/{stage,store,http}.go`（+`stage_test.go`） | 三档与派生纯函数、按会话一行的存储、两条路由 |
| 服务 | `services/director/cmd/director/main.go` | 挂载舞台路由 |
| 迁移 | `infrastructure/database/migrations/0022_stage.sql` | `app.stage_config`，只加表 |
| 用户端 | `apps/companion_client/lib/stage/{stage_models,stage_controller,stage_placeholder}.dart` | 模型、控制器（本地先生效 + 回执枚举）、占位组件与三档切换 |
| 用户端 | `apps/companion_client/lib/main.dart` | 房间页接入；共享显示下不给入口 |
| 用户端 | `apps/companion_client/test/stage_controller_test.dart` | 六条单测：取用新版本、旧版本 ignored_stale、共享被拒 degraded、断网隐藏仍生效、closed 不可选、结束后关闭 |
| 门禁 | `scripts/stage-scenario.ps1`（新增）、`scripts/acceptance.ps1` | CP5a 阶段与 st1–st5 |

## 3. 命令与结果

```powershell
go build ./services/director/...              # 通过
go vet   ./services/director/...              # 通过
go test  ./services/director/...              # 通过（stage 新增 9 个用例）
pwsh scripts/check-contracts.ps1              # 通过 21 / 失败 0（契约 1.13.0）
pwsh scripts/stage-scenario.ps1 -Case all     # 通过 12 / 失败 0
pwsh scripts/acceptance.ps1 -Stage CP5a -ProductDocsRoot product/docs   # 通过 4 / 失败 0
回归：CP3 / CP4a / CP4d                        # 退出码全 0
cd apps/companion_client; flutter analyze     # No issues found
cd apps/companion_client; flutter test test/stage_controller_test.dart  # All tests passed
```

## 4. 未解决风险

1. **`compact` 与 `static` 视觉相同。** 没有动作目录（CP5b）时两者只是同一个静态占位，界面已写明"更丰富的表现会在后续版本出现"。验收时不要把它当缺陷。
2. **可见性不跨场保存。** 本轮按 52 §3.2 处理：本场控制不落偏好；"下次默认值"需要许可卡与到期，属于后续变更。用户每次进房都从 `static` 开始。
3. **舞台状态与会话状态有两次读。** `Get` 先读会话再读舞台配置，两者之间会话可能刚好结束，极端情况下会返回一次 `static` 再下一次 `closed`。收敛方向正确（只会更保守），但存在一次窗口。
4. **`stage.degraded` 只在读取派生时写日志。** 组件异常降级（客户端 `degraded`）目前只体现在返回值里，没有服务端记录；CP5d 的降级统计需要它，届时补。
5. **端侧断网路径靠单测证明。** st2 的断网分支由 `stage_controller_test.dart` 覆盖，没有在真机断网演练。

## 5. 迁移与回退

- `0022` 只新增 `app.stage_config`（无外键、无用户内容），不改既有表。
- **回退方法**：客户端删除「角色画面」一栏与 `lib/stage/` 即回到纯文字；服务端两条路由留着不影响任何既有路径，表也可保留（无读取依赖）。

## 6. 下一阶段阻塞项

- CP5b 需要动作目录与资产台账首版；目录里每个 L0/L1 动作都要能在台账里找到对应占位资产。
- 渲染门（`docs/acceptance/CP5-render-gate-<日期>.md`）尚未开；未过则 CP5b 之后仍不开放真正的连续动作。

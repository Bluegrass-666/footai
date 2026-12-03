# 任务契约：事实流回放适配器与事件时间线

> 依据：`00-产品全貌 §12.2(3) / §7`、`23 §5.4`、`47 §2/§5`、`48 §5`、`46`；模板见 `00-总体开发方案 §4.3`。
> 状态：待确认。确认后进入 `/opsx:propose`，本合同作为 change 的输入与验收依据。
> 本任务不面向真实供应商，只建立可复现的合成事实流与读侧事件线。

## 1. 任务名称

**F-REPLAY-1：事实流回放适配器与事件时间线**

## 2. 用户结果

演示与评测中，一场比赛的事件按时间推进进入事实账本；用户主动提问「刚才发生了什么」时，角色只引用已确认事件回答；事件被更正或撤回后，时间线与回答一起收敛，不保留旧结论。

## 3. 为什么现在做

- 最终形态要求「接入比赛的事实时间流」；当前只有静态赛程 fixture 刷新（`services/facts/cmd/refresh` 明确不发网络请求）和手工账本条目，`demo-001` 的 1:0 是手工写入。
- 读侧已完整：`facts companion-snapshot` 已输出 `confirmed_slots / pending_slots / corrections`，`companion` 的 `factGate` 只放行快照内槽位。缺少的是把事件流水灌进账本的那一段，以及用户可主动查看的事件线。
- 真实供应商接入属首轮非目标，需要单独的选型、许可与决策记录；先用合成回放证明整条管线，后续只替换上游适配器实现。

## 4. 允许改动的模块

| 模块 | 允许的改动 | 备注 |
|---|---|---|
| `packages/contracts/openapi/openapi.yaml` | 新增 `GET /v1/matches/{id}/timeline` 与响应 schema；`info.version` 2.1.0 → 2.2.0 | 纯增量，不改既有端点 |
| `packages/contracts/README.md` | 版本表新增 2.2.0 行 | 与 openapi 同步 |
| `services/facts/internal/replay/`（新建） | 回放脚本解析、按时推进、生成候选批次 | 不直接写库，复用 `store.ApplyCandidates` |
| `services/facts/cmd/replay-stream/`（新建） | 回放驱动 CLI（脚本路径、倍速、dry-run） | 不引入 daemon、定时轮询或网络 |
| `services/facts/internal/store/timeline.go`（新建） | 只读时间线查询 | 只读账本与快照，不改写 |
| `services/facts/cmd/facts/main.go` | 注册 timeline 路由 | 只注册只读端点 |
| `infrastructure/database/migrations/0027_replay_source.sql`（新建） | 插入 `demo-replay` 来源登记行（`synthetic=true`、`tier=S3`、`state=active`）与一条 `fact_source_refs` 场次映射，可重复执行 | 不改表结构、不新增数据表；映射是账本解析外部场次所必需 |
| `scripts/replay-stream.ps1`（新建） | 本地回放编排 | 不含生产口令 |
| `packages/evaluation/cases/`（新增用例文件） | 回放场景用例与断言 | 只用合成数据 |
| `docs/tasks/`、`docs/handover/` | 本合同与交付记录 | — |

## 5. 明确禁止触及的模块与资料

- `services/companion`（含 `llm`、`prompts`、`gate`）——问答与事实门禁不改
- `services/voice`、`services/tts`、`services/director`、`services/gateway`、`services/realtime`、`services/privacy`
- `apps/companion_client`——客户端事件时间线另立合同
- 任何 `FEATURE_*` 默认值
- 任何真实供应商、真实赛事数据、外部网络请求
- `store.ApplyCandidates` 的确认语义、冲突策略与槽位集合
- 用户资料、会话内容、真实用户数据

## 6. 输入事实与不确定项

**已确认事实**

- 账本槽位仅 `match_stage`、`goal_event`、`match_end`（`0011_fact_ledger.sql` 约束）。
- `ApplyCandidates` 要求来源 `tier=S3` 且 `state=active`；非运营模式下无冲突即自动确认，互斥候选建冲突簇并保持等待；`correct` / `retract` 只追加新条目。
- `operation_id` 全库唯一，是现成的幂等键；`ledger-apply` CLI 已存在。
- `companion-snapshot` 已返回 `confirmed_slots`（含 `minute`）、`pending_slots`、`corrections`。
- `fact_sources` 已有 `synthetic` 布尔列。
- 演示比赛 `demo-001` 当前快照 v2、已确认 1:0。

**不确定项与保守默认**

| 不确定项 | 保守默认 | 何时停下 |
|---|---|---|
| 回放事件是否自动确认 | 复用现有非运营模式：无冲突即确认，有冲突等待 | 若产品要求「先候选、人工确认」，停止并改口径 |
| 时间线是否做会话级可见性 / 防剧透过滤 | 不做：时间线只返回公共快照已有的已确认内容；`pending` 只给槽位与原因，不给候选内容 | 若需要按会话进度过滤，停止并另立合同 |
| 回放节奏 | 默认 1 个比赛分钟 = 1 秒墙钟，`-speed` 可调；只影响演示，不影响账本 | 需要与真实转播对齐时另议 |
| 卡牌、换人、伤病等事件 | 本轮不支持；只回放进球、比赛阶段、终场 | 需要新槽位时停止，先改合同与迁移 |
| 回放来源资质 | `demo-replay`，`synthetic=true`，`tier=S3`，`license_scope` 写明「合成演示数据」 | 若评审要求来源分级更严，停止 |

## 7. 状态与合同变化

- **新增只读端点**：`GET /v1/matches/{id}/timeline`
  - 查询参数：`after_position`（默认 0）、`limit`（默认 50，上限 200）
  - 响应：`match_id`、`snapshot_version`、`ledger_position`、`state`、`completeness`、`visibility`、`events[]`、`pending[]`
  - `events[]`：`event_key`、`slot`、`kind`、`minute`、`team`、`status`（`confirmed` / `corrected` / `retracted`）、`score_after`、`position`
  - `pending[]`：`slot`、`reason`、`position`；**不含候选载荷**
  - 未知场次 → 404；来源停用不影响读侧
- **合同版本**：2.1.0 → 2.2.0（向后兼容，只新增端点）；`packages/contracts/README.md` 同步一行
- **来源登记**：新增 `demo-replay` 行，不改既有 `demo-fixture` 与 `demo-001`
- **账本与快照**：写入路径不变，快照版本由现有投影自然递增；不新增表、不改列
- **客户端**：本任务不改；未升级客户端不受影响

## 8. 可访问与隐私要求

- 时间线只包含公共事实：已确认 / 已更正 / 已撤回事件与待确认槽位名，不返回来源凭据、内部争议细节或候选载荷。
- 所有回放数据为合成数据，不含真实用户内容或真实赛事账号。
- 状态必须用文字标签表达（已确认 / 确认中 / 已更正 / 已撤回），不得只靠颜色或动效区分。
- 不新增用户数据类别、不扩大保留、不新增外部发送。

## 9. 验收情境

| # | 情境 | 步骤 | 期望 |
|---|---|---|---|
| A1 | 正常进球 | 回放脚本推进到进球分钟 | 账本新增候选+确认；快照版本递增、比分按事件变化；timeline 出现该事件；companion 回答引用该槽位 |
| A2 | 待确认 / 冲突 | 同一槽位注入互斥候选 | 建冲突簇；timeline 标「确认中」且不给候选内容；比分不前进；角色使用不确定语言或保持安静 |
| A3 | 更正 / 撤回 | 对已确认进球执行 `correct` / `retract` | timeline 标「已更正 / 已撤回」；比分回滚；后续回答不再引用旧结论 |
| A4 | 重复投递 | 用同一 `source_version` 再跑一次脚本 | 幂等：`unchanged` 全量，不产生重复条目与版本跳变 |
| A5 | 乱序 / 迟到 | 事件以错误顺序投递 | 按账本 `position` 收敛；不出现负比分或阶段倒退 |
| A6 | 安静 / 结束 | 回放期间会话处于安静或已结束 | 不触发自动声音或自动文字（既有 director 门禁）；用户主动提问仍可有文字回答 |
| A7 | 删除 | 删除本场会话后读取 timeline | 响应仍只含公共事实，不含任何会话或用户字段；无旧内容回写 |
| A8 | 无障碍与降级 | 读取 timeline 与提问 | 状态为文字标签；facts 不可达时客户端保留文字与状态路径，不假装有新事件 |
| A9 | 未知场次 / 来源停用 | 请求不存在场次；把 `demo-replay` 置为 stopped 后回放 | 未知场次 404；来源停用后写入被拒绝，已写账本与时间线不受影响 |
| A10 | 旧客户端兼容 | 不升级客户端访问既有端点 | 既有响应语义不变；新增端点不影响旧路径 |

## 10. 失败、取消与回退条件

- **驱动中断**：已提交条目保留；重启后按 `source_version` 幂等续跑，不重复确认。
- **冲突未决**：保持等待，不自动确认、不推进比分；时间线显示确认中。
- **来源停用 / 过期**：`ApplyCandidates` 拒绝写入（既有检查），不产生半成品确认。
- **回退**：停止驱动进程；对已写入事件追加 `retract`（不物理删除）；代码回退删除新命令与端点；来源行可置 `stopped` 而不删账本；本任务无破坏性迁移。
- **合同回退**：timeline 为纯增量，删除端点不影响 2.1.0 客户端。

## 11. 本地运行命令

```powershell
go build ./packages/gokit/... ./services/facts/...
go test ./services/facts/...
pwsh scripts/check-contracts.ps1
pwsh scripts/replay-stream.ps1 -Script packages/evaluation/cases/fixtures/replay-demo-001.json -Speed 60
curl http://127.0.0.1:8081/v1/matches/demo-001/timeline
pwsh scripts/acceptance.ps1 -Stage <代号由 propose 确定> -ProductDocsRoot product/docs
```

## 12. 交付物

- 本任务契约（确认版）
- OpenSpec change（proposal / design / specs delta / tasks）
- 代码与单元测试（回放驱动、时间线读端点、幂等与冲突路径）
- 合成回放脚本与评测用例（覆盖 A1–A10 中可自动化的部分）
- openapi 2.2.0 与 contracts README 版本行
- 命令输出证据（build / test / contract check / 场景结果）
- 交接记录：变更摘要、文件清单、未解决风险、回退方法

## 13. 停止条件

出现任一项即停止施工并提交问题卡，保持能力关闭：

- 需要新增事实槽位（卡牌、换人等）或改动账本表结构
- 需要改变 `ApplyCandidates` 的自动确认、冲突或幂等语义
- 需要会话级可见性 / 防剧透过滤的产品决策
- 需要改动 `companion`、`director`、客户端或任何禁止模块
- 需要新增用户数据类别、扩大保留或外部发送
- 任一门禁失败或验收情境无法通过

## 14. 子任务拆分（propose 时按此建 tasks）

1. **T1 合同**：openapi timeline 端点与 schema，版本 2.2.0，contracts README 同步。
2. **T2 来源与驱动**：`demo-replay` 来源登记（迁移 0027）+ 回放脚本格式 + 驱动（幂等、倍速、dry-run）。
3. **T3 读端点**：timeline 查询（只读、分页、pending 无载荷）+ 单元测试。
4. **T4 场景验收**：合成脚本、A1–A5/A9 自动化，A6–A8 人工或集成验证。

## 15. 不在本契约（需另立合同）

- 客户端事件时间线 UI（`apps/companion_client`）
- 真实赛事供应商接入（选型、许可、映射、轮询/订阅、健康监控）
- 卡牌 / 换人 / 伤病等新增事实槽位
- 会话级防剧透过滤与导演联动

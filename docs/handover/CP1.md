# CP1 交接记录：陪看回合运行时（回合、控制版本与快照投影）

> 结论：**回合与控制链成立**；生成与文字回应属 CP2，尚未接入，故不称"能问答"。
> 变更：`add-companion-turn-runtime`（OpenSpec，位于 `C:\Users\PC\Desktop\黑小松`）｜ 记录日期：2026-11-28 ｜ 记录人：施工方（AI 协作）｜ 复核人：待指定

## 交付

- `services/companion`（8082）从健康检查空壳改为回合运行时：
  - `internal/turn`：十态状态机，`cancelled` 可从任何非终态进入且不可逆。
  - `internal/store`：回合读写、`(session_id, client_nonce)` 幂等、按 `from` 状态做乐观并发、超时收敛。
  - `internal/gatewayclient`：读会话与 `control_version`，超时 800ms，缺字段视为不可用。
  - `internal/factsclient`：读会话范围快照，超时 800ms。
  - `internal/httpapi`：建立、读取、取消、SSE 四条路由；SSE 推 `reply.planned` / `reply.ready` / `reply.cancelled` / `session.degraded`。
- `services/facts`：新增 `GET /v1/matches/{id}/companion-snapshot?session_id=`，只投影 `match_stage` / `goal_event` / `match_end`，待确认槽位只给槽位名与原因。
- 迁移 `0017_companion_turns.sql`：表 + 两个索引 + 字段注释，**无回复正文列**。
- 契约 `1.6.0`：新增 5 条路径、`CompanionTurn`/`CompanionTurnCreate`/`CompanionSnapshot` 三个 schema；`buildinfo.ContractVersion` 同步。
- 事件清单：新增 `reply.planned`、`reply.ready`、`reply.cancelled`、`fact.invalidated`、`session.degraded`；事件域新增 `reply`。
- 术语表：新增「陪看回合」「回应计划」「生成桩」。
- 门禁：`acceptance.ps1` 加 `CP1`/`CP2`/`CP3`；新脚本 `scripts/companion-scenario.ps1 -Case cp1`。

## 范围内的既有缺陷修复

`services/voice/cmd/voice/main.go` 曾把识别器写死为 `asr.NewStub(asr.ModeFinalFixed)`，`VOICE_ASR_MODE=uncertain` 从来没生效过。这会让 `VP2` 的 V7 永远失败，也说明"不确定路径"此前没有被真正验证。已改为 `asr.NewStub(mode)`，`VP2` 复跑 4/0/0/0。

## 证据

| 项目 | 命令 | 结果 |
|---|---|---|
| 契约 | `pwsh scripts/check-contracts.ps1` | 19/19 通过，契约版本 1.6.0 |
| CP1 场景 | `pwsh scripts/companion-scenario.ps1 -Case cp1` | 15/15 通过 |
| CP1 门禁 | `pwsh scripts/acceptance.ps1 -Stage CP1 -ProductDocsRoot <黑小松>/docs` | 4/0/0/0 → 通过，报告 `docs/acceptance/CP1-20261128.md` |
| VP2 回归 | `pwsh scripts/acceptance.ps1 -Stage VP2 -ProductDocsRoot <黑小松>/docs` | 4/0/0/0 → 通过 |
| Go 单测 | `go test ./services/companion/... ./services/facts/...` | 全部通过 |
| 数据库用例 | `POSTGRES_DSN=<dsn> go test ./services/companion/internal/store/` | 4/4 通过（无 DSN 时自动跳过） |
| 空库迁移 | 逐条 `psql` 应用 `0001`–`0017` | 成功；`companion_turns` 无正文字段 |
| 契约版本一致 | `curl :8082/version` | `contract_version=1.6.0` |

数据库用例覆盖：同 nonce 只产生一行；重复取消幂等且终态迁移冲突；超时收敛只影响过期行；呈现结果不写正文。

## 未验证 / 已知限制

1. **生成链路未接**：`Generator` 为 nil，回合停在 `received`。"生成中取消后迟到结果不呈现"这条只能等 CP2 接上真实生成后再验，现在只证明了状态机与取消接口的语义。
2. **防剧透前沿未接**：本快照只保证"候选与冲突不进结论"。用户看到第几分钟（观看前沿）属 48 号资格判定，本端点**不替代**它。严格档位下"该槽位不出现"目前只在 `pending_slots` 层面成立。
3. **槽位覆盖有限**：账本只有三个槽位，换人、伤停、红黄牌本版本表达不了，模型也不得补充。
4. **SSE 为进程内分发**：没有跨进程可靠投递，重连不补发；属 55 号。
5. **前端未接**：房间页还没有输入框，`voice` 的 adopt 仍只记时刻（CP2）。

## 下一步（CP2）

1. 确定性分类器与回应计划（三类交给模型，情绪与风险走固定文案）；
2. LLM 客户端 + 桩（`COMPANION_LLM_MODE=stub|live`）；
3. 五道门（控制、事实、关系、安全、长度）；
4. 房间页输入框与"采用后预填"；
5. `-Case cp2` 场景与 4 项人工清单。

# CP2 交接记录：回应计划、生成与三道门

> 结论：**CP1 与 CP2 均成立**：桩模式全绿，真模型（deepseek-chat）跑通，4 项人工判定经负责人确认。仍不称"生产可用"：真浏览器端到端、灰度与观测未做。
> 变更：`add-companion-turn-runtime`（OpenSpec，位于 `C:\Users\PC\Desktop\黑小松`）｜ 记录日期：2026-11-28 ｜ 记录人：施工方（AI 协作）｜ 复核人：待指定

## 交付

- `services/companion/internal/plan`：确定性分类器（控制 / 事实查询 / 待确认 / 情绪 / 风险），判不准归入待确认；回应计划的句数上限固定为 2，呈现策略固定 `text_only`。
- `services/companion/internal/llm`：OpenAI 兼容客户端 + 桩；`COMPANION_LLM_MODE=off|stub|live`。桩是确定性的，`stub: true` 写在输出里，不会被当成真模型结果。
- `services/companion/internal/gate`：五道门按固定顺序执行（控制 → 事实 → 关系 → 安全 → 长度）；关系与安全门拒绝，事实与长度门降级。
- `services/companion/internal/httpapi/run.go`：回合推进、二次核对（回合状态 + 控制版本 + 快照版本）、固定文案呈现、SSE 推 `reply.planned` / `reply.ready` / `reply.cancelled` / `session.degraded`。
- 控制命令真的执行：安静走 `PATCH /controls`（带 `expected_version`），结束走 `POST /end`，停止走取消端点。
- `scripts/companion-scenario.ps1 -Case cp2`：9 条场景，含一条慢生成下取消的反例。
- `docs/acceptance/companion-manual-check.md`：4 项人工清单与截图位。

## 施工中发现并修复的缺陷

1. **取消后的迟到结果会覆盖 terminal 状态**：用户在生成中点停止，结果仍然被写成 `presented`。原因是取消走 companion 自己的端点，不推进 gateway 的控制版本，二次核对只看了 gateway。修复分三处：
   - `runTurn` 在生成后先读回合自身状态，已取消即丢弃；
   - `MarkPresented` / `MarkBlocked` 的 SQL 增加终态排除，返回 `ErrStateConflict`；
   - 新增数据库用例 `TestMarkPresentedRejectsCancelledTurn`，并把它做成 `-Case cp2` 的反例场景（`COMPANION_LLM_STUB_DELAY_MS=2500` 模拟慢生成）。
   这条是 CP2 最重要的证据：**反例比主路径先发现了真 bug**。
2. **验收脚本会漏杀进程**：重启 companion 时新进程没有替换进列表，`finally` 杀不到，端口被占住，下一轮用例跑在旧进程上。已修，并用端口检查确认无残留。

## 证据

| 项目 | 命令 | 结果 |
|---|---|---|
| 场景 | `pwsh scripts/companion-scenario.ps1 -Case cp2` | 9/9 通过 |
| 门禁 | `pwsh scripts/acceptance.ps1 -Stage CP2 -ProductDocsRoot <黑小松>/docs` | 4/0/0/0 → 通过，报告 `docs/acceptance/CP2-20261128.md` |
| 门禁回归 | `-Stage CP1` / `-Stage VP1` / `-Stage VP2` | 均 4/0/0/0 |
| CP3 占位 | `-Stage CP3` | 明确"未实现"并阻断，不冒充通过 |
| Go 单测 | `go test ./services/companion/... ./services/facts/... ./services/voice/...` | 全部通过 |
| 数据库用例 | `POSTGRES_DSN=<dsn> go test ./services/companion/internal/store/` | 5/5 通过 |

场景覆盖：事实查询出文字、情绪走固定文案、风险被拒绝、安静命令真的改了会话、控制回确认文案、慢生成中取消后不呈现、候选槽位不产出结论、事实不可达时降级且不留空白。

## 未验证 / 已知限制

1. ~~真模型未跑~~ → 已补：2026-11-28 02:58 用 `deepseek-chat` 跑通，原始回答在 `docs/acceptance/CP2-live-20261128.md`，4 项人工判定经负责人确认（`companion-manual-check.md`）。
   仍要注意的边界：情绪与风险两类走固定文案，不经过模型，所以"模型语气"只影响事实查询那一条。
2. **防剧透前沿仍未接**：与 CP1 相同，快照只保证候选与冲突不进结论，观看前沿属 48 号。
3. **分类器是关键词表**：中文表达变体会漏判，判不准时落到"还在核对"的固定文案。已按"宁可保守"取舍，但代价是某些正常提问会被答成"还在核对"。
4. **SSE 仍是进程内分发**：断线不补发，属 55 号。
5. **`session.degraded` 已登记并会发出**，但前端目前只根据 `reply.ready` 的 `class` 渲染降级文案。

## 放行判断

CP2 放行：脚本 9/9、门禁 4/0/0/0、真模型取证齐、4 项人工判定已确认。对外表述仍限定为"首轮受控试点"，不承诺全天候、不承诺跨设备。

## 下一步（CP3）

1. `text_only=false` 的解禁与合成合同（需单独一张卡）；
2. `services/tts` 与 `audio.ready` / `playback.changed`；
3. 播放资格的四次核对与播放中打断（V3、V4、V9）；
4. 首声延迟预算与音色选型。

## 反向演练（放行前必须过）

| 反例 | 命令 | 观察到什么 | 结论 |
|---|---|---|---|
| 生成中取消后迟到结果 | `companion-scenario.ps1 -Case cp2`（桩延迟 2500ms，500ms 时取消） | 回合保持 `cancelled`，`presented_at` 为空 | 修完 bug 后通过 |
| 同一幂等键连发三次 | `-Case cp1` | 只建一行，三次返回同一 `turn_id` | 通过 |
| 槽位为候选时问"进了吗" | `-Case cp2`（账本插 `candidate`，快照状态 waiting） | 回合 `presented` 且 `reply_class=fact_pending`，无结论词 | 通过 |
| 结束后提交 | `-Case cp1` | `409 COMPANION_SESSION_NOT_ACTIVE`，不落库 | 通过 |
| facts 停机 | `-Case cp2`（停掉 facts 后新建回合） | 降级为"暂时读不到本场信息"，输入框不受影响 | 通过 |

## 前端（房间页问答入口）

- 新增 `lib/ask/ask_api.dart`（回合建立、取消、读取、SSE）与 `lib/ask/ask_panel.dart`（输入框、发送、停止、状态行、正文），挂在 `RoomPage` 的 `VoicePanel` 上方。
- 用户文案与施工设计 §4.3 一致：`正在整理`、`先写一句再发。`、`本场已经结束，问答已停止。`、`这一轮已停止。`、超时用`这次没有及时整理好，你可以继续看比赛或改用文字。`
- 采用链路打通：`voice_turn.dart` 的 `adopt({editedText, onAdopted})` 把用户编辑后的文字交给 `RoomPage`，预填输入框并在下一次发送时带上 `source_voice_turn_id`；服务端 `/adopt` 仍然只记时刻。
- 未引入任何新依赖；UUID 用 `dart:math` 生成；基址走 `String.fromEnvironment('COMPANION_BASE_URL')`，与既有服务地址写法一致。

验证（本机实际执行）：

| 命令 | 结果 |
|---|---|
| `flutter test`（apps/companion_client） | 37 passed / 0 failed |
| `flutter analyze` | No issues found |

前端仍是**未在真实浏览器里跑过端到端**：单测覆盖了等待、正文、结束态、会话结束禁用、采用预填，但没有对着真实服务点一遍。这一项列在人工清单里一起验。

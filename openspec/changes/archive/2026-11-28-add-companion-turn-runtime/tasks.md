# Tasks

## 1. 先修既有失效点

- [x] 1.1 修正 `scripts/voice-scenario.ps1` 中 adopt 必须 404 的过期断言，改为断言 `409 TRANSCRIPT_NOT_FINAL`，验证方式：`acceptance.ps1 -Stage VP2` 复跑回到全绿并生成当日报告
- [x] 1.2 在 `scripts/check-contracts.ps1` 的 `businessPaths` 增加 companion 回合与 companion-snapshot 两条路径，验证方式：`check-contracts.ps1` 在路径尚未写入 openapi 时按预期报缺，写入后通过

## 2. 契约与数据（CP1）

- [x] 2.1 新增 `infrastructure/database/migrations/0017_companion_turns.sql`（表、两个索引、字段注释），验证方式：空库与已有库各迁移一次均成功，`\d app.companion_turns` 显示无正文列
- [x] 2.2 `packages/contracts/openapi/openapi.yaml` 升到 1.6.0，登记 5 条路径与状态枚举，验证方式：`check-contracts.ps1` 通过，`/version` 返回同一 `contract_version`
- [x] 2.3 `packages/contracts/events/events.md` 增 `reply.planned`、`reply.ready`、`fact.invalidated`、`session.degraded`，验证方式：事件表每行都有用户后果与失败行为，三处词汇一致检查通过
- [x] 2.4 `packages/contracts/domain/glossary.md` 增「陪看回合」「回应计划」「生成桩」三条，验证方式：招标词一致检查（`acceptance.ps1` 基线）通过

## 3. 回合运行时（CP1）

- [x] 3.1 实现 `services/companion/internal/turn/turn.go` 十态状态机与转换表，验证方式：`go test ./services/companion/internal/turn/` 覆盖合法与非法转换，含"cancelled 不可逆"
- [x] 3.2 实现 `internal/gatewayclient`，读会话与 `control_version`，超时 800ms，验证方式：单测覆盖正常、超时、会话不存在三种返回
- [x] 3.3 实现 `internal/store`：回合读写、`UNIQUE(session_id, client_nonce)` 幂等、过期清扫，验证方式：单测覆盖重复提交返回原回合、清扫只影响应过期的行
- [x] 3.4 实现 `internal/httpapi`：建立、取消、查询、SSE 四条路由与错误映射，验证方式：`go test ./services/companion/internal/httpapi/` 覆盖幂等、会话已结束 409、跨会话 404
- [x] 3.5 把 `cmd/companion/main.go` 接上路由与清扫，删除"不生成任何内容"注释，验证方式：`go build ./...` 通过，`GET /healthz` 与 `POST /v1/companion-turns` 均可达

## 4. 事实投影端点（CP1）

- [x] 4.1 在 `services/facts` 新增 `GET /v1/matches/{id}/companion-snapshot`，只投影三个槽位，候选只给槽位名与原因，验证方式：单测断言候选内容不出现在响应中，`version` 与 `ledger_position` 来自同一次读取
- [x] 4.2 实现 `services/companion/internal/factsclient` 消费该端点，验证方式：单测覆盖成功、不可达、返回结构非法三种情况，不可达时回合进入 `degraded`

## 5. CP1 门禁与证据

- [x] 5.1 新建 `scripts/companion-scenario.ps1 -Case cp1`，覆盖取消失效、幂等、会话结束拒建、跨会话隔离、不落原文五条，验证方式：脚本退出码 0/1 与断言一一对应
- [x] 5.2 `scripts/acceptance.ps1` 的 `ValidateSet` 与阶段主体加 `CP1`，验证方式：`acceptance.ps1 -Stage CP1` 生成 `docs/acceptance/CP1-<YYYYMMDD>.md`
- [x] 5.3 写 `docs/handover/CP1.md` 记录已验证项、未验证项与已知限制，验证方式：文档里的每条命令照抄可执行

## 6. 分类与回应计划（CP2）

- [x] 6.1 实现 `internal/plan` 确定性分类器（五类，判不准取保守类），验证方式：表驱动单测覆盖五类与三类边界输入，含"含停止字样附带问题"归控制命令
- [x] 6.2 实现回应计划产出（必须要点、禁止模式、句数上限、呈现策略、两个版本号），验证方式：单测断言计划不含模型调用，且 `max_sentences` 恒为 2
- [x] 6.3 实现四类固定文案的集中登记与版本比对，验证方式：单测断言情绪与风险两类走固定文案，代码路径不进入生成

## 7. 生成与三道门（CP2）

- [x] 7.1 实现 `internal/llm/client.go`（OpenAI 兼容，6 秒超时）与 `stub.go`（`COMPANION_LLM_MODE=stub` 时固定返回），验证方式：单测在 stub 模式下产出确定性结果，`stub: true` 标记存在
- [x] 7.2 实现结构化输出解析与失败降级，验证方式：单测覆盖非 JSON、缺字段、超长、快照外事实四种输入均落到 `degraded` 且不呈现原文
- [x] 7.3 实现 `internal/gate` 五道门（控制、事实、关系、安全、长度，顺序固定），验证方式：单测覆盖每道门单独拦截，以及控制门优先于其余四门
- [x] 7.4 把生成与门禁接进 `internal/httpapi`，含 SSE 推送 `reply.planned`/`reply.ready`，验证方式：集成测试断言"生成中取消后不推送 `reply.ready`"

## 8. 前端入口（CP2）

- [x] 8.1 新建 `lib/ask/ask_api.dart` 与 `ask_panel.dart`，在 `RoomPage` 接入输入框与状态显示，新增 `COMPANION_BASE_URL`，验证方式：`flutter test` 覆盖"正在整理→正文→降级"三种显示
- [x] 8.2 让 `voice_turn.dart`/`voice_panel.dart` 把采用后的编辑文字交出去并预填输入框，验证方式：`flutter test` 断言"改了再发"发出的是编辑后文字且带来源回合标识
- [x] 8.3 在结束后禁用整块入口，且语音面板不可用时输入框不受影响，验证方式：widget 测试覆盖结束态与语音不可用态
- [x] 8.4 更新 `apps/companion_client/README.md` 的构建说明（保留 `--no-web-resources-cdn` 与字体说明），验证方式：按文档命令构建出的页面中文不显示方框

## 9. CP2 门禁与证据

- [x] 9.1 `companion-scenario.ps1` 增 `-Case cp2`，覆盖已确认比分、待确认进球、严格保护切换、风险拒绝、模型超时、事实不可达，验证方式：每个场景一个退出码，失败时打印断言差异
- [x] 9.2 `acceptance.ps1` 加 `CP2` 阶段与 `CP3` 占位（显式标记未实现并返回非零），验证方式：`-Stage CP2` 全绿，`-Stage CP3` 明确报"未实现"
- [x] 9.3 写 `docs/acceptance/companion-manual-check.md` 四项人工清单（待确认语气、共情不带压力、风险拒绝、结束后安静），验证方式：清单可勾选并附截图路径
- [x] 9.4 写 `docs/handover/CP2.md`，区分已证实、待验证、未做与负责人待决，验证方式：四个分区都存在且无空泛条目

## 10. 集成检查

- [x] 10.1 跑完反向演练五条（生成中取消、三次幂等、冲突槽位无结论、结束后拒建、facts 停机降级），验证方式：每条有命令、输出与结论，任一失败则不进入放行评审
- [x] 10.2 用真模型跑一遍四条人工项，记录模型名、时间与结论，验证方式：报告里能看到"stub 绿灯 + 人工结论"两段，缺一段视为未验收

## Workflow follow-up

- 归档前确认 `openspec validate --strict` 通过，并把 `companion-turn`、`companion-reply` 两个新能力同步进主规格。
- CP3（TTS 与播放）不在本变更内，归档后另开提案。

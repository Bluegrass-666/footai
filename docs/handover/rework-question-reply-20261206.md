# 提问不再回「还在核对」：待确认与陪聊改为短回应（2026-12-06）

变更：`openspec/changes/rework-question-reply`。

## 用户结果

回放房间里问任何问题都不再固定回「这条信息还在核对，我先不把它当作结论。」：
待确认、情绪、寒暄和一般陪聊由模型生成 15–22 字短回应；已选主队时领先分享激动、落后安慰并表达还有悬念；
未选主队也做语义情绪提取，但保持中性。连续两次不会完全相同。

## 实现要点

- 分类：判不准与空输入从 `fact_pending` 改为 `KindChat`；待确认只在明确事实提问且相关槽位待确认时使用。
- 语义情绪：安全判定之后，对所有非安全输入（含未选主队）调用一次 `llm.Labeler`（`celebration / comfort / fact_query / other`，800ms）；标签只选择计划类型，不产出计划字段、不改变安全结论。未选主队传 `none`。
- 路由：celebration/comfort → `support`；fact_query → 事实路径（相关槽位待确认时 `fact_pending`）；other → `chat`。标签不可用/非法时用 `plan.DetectMood` 的确定性线索回落。
- 待确认、情绪、陪聊：走「计划 → 生成 → 五道门 → 呈现」，模型提示词不交快照、不给比分数字，禁止确认待确认事件；`comfort` 提示先安慰「别灰心」并表达还有悬念、比分可追，不承诺结果。
- 事实门新增散文级拦截：待确认槽位的结论性表述（如「是红牌」「进了」）直接降级；`fact_claims` 命中待确认槽位同样拦截。
- 短回应校验：15–22 字；同会话与上一句完全相同则重生成一次；仍不合格用按态势轮换的兜底。
- 事实问答不压缩到 15–22 字，仍受两句/120 字上限；控制、风险、关系边界、危机路径优先级不变，且不调用情绪标签。
- 提示词版本：`packages/prompts/companion-short-reply/v2.md` 与 `packages/prompts/companion-mood-label/v1.md`。

## 验证

| 项 | 结果 |
|---|---|
| `go test ./services/companion/...` | 全绿 |
| 新增 plan 用例：分类默认、短预算、兜底长度、标签映射、确定性情绪线索 | 通过 |
| 新增 gate 用例：待确认散文拦截、短回应长度 | 通过 |
| 新增 httpapi 用例：待确认/陪聊走模型、连续两次不同、celebration/comfort/other/fact_query 路由、标签超时/非法回落、安全路径不取标签 | 通过 |
| 新增 llm 用例：短回应注入态势与情绪标签 | 通过 |
| `pwsh scripts/check-contracts.ps1` | 25/0（契约未变，仍 2.23.0） |
| `pwsh scripts/check-eval-cases.ps1` | 20 条用例通过（新增 4 条 `CP-REPLY-*`） |
| `pwsh scripts/run-evals.ps1` | 20/20 通过（含新增 4 条）；报告在临时目录，未入库 |
| `go build ./packages/evaluation/runner` | 通过 |
| staging 回放手测 | 6 条问答通过：无固定文案、15–22 字、重复不同、事实完整；记录见 `docs/acceptance/rework-question-reply-20261206.md` |
| staging 去模板复测 | 连续 4 次安慰不再固定复用「别灰心 + 还能追」，按角度换落点；记录见同一验收文件「追加」 |

## 未验证 / 已知

- **staging 已部署并手测 6 条**：companion 新二进制已替换，旧版备份 `/hy-tmp/fc/bin.bak-question-reply-20261206/companion`；`/healthz` 200。真实回放问答见 `docs/acceptance/rework-question-reply-20261206.md`。
- **待确认事实未在 staging 手测**：该场没有待确认槽位；向共享演示账本注入冲突进球属于改共享数据，未获授权；负责人 2026-12-06 明确这一项暂不验证。行为由 Go 单测与 gate 覆盖。
- **没有浏览器截图**：本次是 API/SSE 级真实链路测试，未驱动网页房间。
- **Eval 已跑通 20/20**：`packages/evaluation/runner` 通过 SSE 回收 `reply.ready` 正文，新增 4 条 `CP-REPLY-*` 用例（庆祝、焦虑、一般陪聊、事实路径）。待确认槽位、领先/落后、连续重复、模型失败仍未做成确定性 eval 用例：`demo-001` 在实际库中没有待确认槽位，强行加会走成普通事实问答；这部分目前由 Go 测试与 CP2 手测覆盖。
- 15–22 字对部分语境可能偏短；事实问答已豁免。
- 「完全不一样」只保证连续两次不完全相同，不保证每个词都不同。
- 情绪标签的语义质量（是否真的接住开心/焦虑）只能人工复核；确定性门只保证长度、类别与不落固定文案。

## 回退

回滚 companion 二进制即可恢复旧分流与固定文案；无数据库、接口或客户端协议变更。

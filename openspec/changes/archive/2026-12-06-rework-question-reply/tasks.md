# Tasks

## 1. 分类与计划

- [x] 1.1 在 `services/companion/internal/plan` 增加 `KindChat`，把空输入与关键词判不准的输入从 `KindFactPending` 改归 `KindChat`；只让“明确事实提问 + 相关槽位待确认”进入 `KindFactPending`。验证：`plan_test` 覆盖空输入、普通闲聊、事实+待确认、控制/风险/关系优先。
- [x] 1.2 从用户可见路径移除 `CopyFactPending` 与 `CopyFactConflict` 的固定文案分支，保留控制/风险/关系/危机文案。验证：`run_test` 中断言任何路径都不再返回这两句。
- [x] 1.3 在 `plan.Build` 为 `KindFactPending`、`KindSupport`、`KindChat` 增加 15–22 字短回应约束；`KindFactQuery` 保持两句/120 字上限。验证：`plan_test` 断言各计划的长度字段。

## 2. 生成与门禁

- [x] 2.1 在 `services/companion/internal/llm` 增加待确认与一般陪聊的提示词分支：只给已确认比分、主队处境与“相关槽位在核对”，明确禁止提及/确认待确认事件；短回应温度保持高值。验证：提示词单测断言包含待确认禁令且不要求说事件。
- [x] 2.2 在 `run.go` 让 `KindFactPending` 与 `KindChat` 走与 `KindSupport` 相同的“计划 → 生成 → 五道门 → 呈现”链路，控制/风险/关系/危机仍先行。验证：`run_test` 覆盖待确认与闲聊路径均调用生成、均不返回固定文案。
- [x] 2.3 增加服务端 15–22 字校验、同会话上一句去重（相同则重生成一次）与轮换兜底（按 standing/angle，不使用固定文案）。验证：单测覆盖超长/过短、与上一句相同、模型失败三种情况。
- [x] 2.4 扩展事实门：生成文本出现待确认槽位的结论性表述或 `fact_claims` 命中待确认槽位时拒绝该条；重生成一次仍不合格走兜底。验证：单测覆盖“说红牌/点球/进球了”被拦截，中性回应放行。

## 3. 主队与语气

- [x] 3.1 复用 `supportStanding` 与 `supportAngle`，为短回应注入 leading/trailing/drawing/unknown；领先分享激动，落后安慰并表达还有悬念、比分可追，不承诺结果。验证：单测覆盖四种态势的提示词与兜底选择。
- [x] 3.2 未选主队时不注入偏向，仍由模型生成中性短回应（15–22 字）。验证：单测断言未选主队路径不出现队名偏向、不使用固定文案。
- [x] 3.3 对所有非安全输入（含未选主队）调用一次受限模型标签（celebration / comfort / fact_query / other，约 800ms）；标签只选择计划类型，不产出计划字段、不改变安全结论；celebration 分享开心激动，comfort 承认紧张并给一点希望、不承诺结果；标签不可用或非法时回落到确定性线索，仍给 15–22 字回应。验证：单测覆盖 celebration、comfort、fact_query、other、标签超时、非法值、未选主队中性，以及“不落固定文案”。
- [x] 3.4 让短回应不套模板：comfort 只要求“承认紧张 + 给一点希望”，按会话轮换共情/打气/一起等/轻松四个落点，MUST NOT 每次都复用「别灰心」「还能追回来」；celebration 也按角度换落点。验证：prompt 单测断言四个角度与禁复用句；staging 连续问三次 comfort，三次落点不同。

## 4. 回归、评测与验收

- [x] 4.1 更新既有测试与验收口径：`services/companion/internal/httpapi/api_test.go` 中依赖「还在核对」的断言改为“有回应且不结论”；同步 `docs/acceptance/companion-manual-check.md` 的固定文案期望。验证：`go test ./services/companion/...` 全绿。
- [ ] 4.2 新增评测用例：待确认事实提问、领先/落后、连续两次相同问题、模型失败/越界、危机与控制在待确认时仍优先；补 celebration 与 comfort 语义输入、未选主队中性、标签超时/非法回落。验证：`packages/evaluation` 对应用例可离线复跑并给出硬门结果。
- [x] 4.3 在 staging 回放中手测：进房间问待确认事实、问“谁被换下”、领先/落后各问一句；确认无固定文案、短回应 15–22 字、连续两次不同、事实问答完整。验证：`docs/acceptance/` 记录原始问答与截图。
- [ ] 4.4 新增短回应与情绪标签提示词版本文件并登记版本说明；更新 CP2/CP4 相关验收与交接口径，以及 supported-team 未选主队口径。验证：提示词目录存在新版本，文档评审通过。

## Workflow follow-up

- 等评审与验收完成后归档本变更，并同步 `openspec/specs/companion-reply`、`supported-team`、`emotion-intent-routing` 主规格。
- 归档后复查评测硬门与 staging 手测记录。

# Proposal

## Why

CP4a 立了许可、CP4b 接通了召回，但"能不能说"与"怎么说"仍然在同一步：`services/companion` 的关系门是一张硬编码词表（`gate.go` 的 `relationBanned`），它既不是判定依据，也挡不住同一伤害的其它说法；而方案 `51-关系状态、记忆与人格护栏.md` §5.1 要求决策与呈现分离——先算出"允许说什么"，再只按这张卡去说。没有这一层，召回接通后模型就有了把称呼、情绪与比赛瞬间编成一句贴心话的全部材料。

## What Changes

- 回应计划（`plan.Plan`）新增**表达许可卡**：`allowed_intent`、`tone`、`prohibited_patterns`、`required_disclosure`、`must_offer_exit`、`max_sentences`、`relationship_state_version`、`expires_at`。卡片由服务端产出，模型 MUST NOT 修改其中任何字段。
- **判定依据换位**：关系门按"意图 + 关系结构（是否排他、是否施压、是否削弱现实支持、是否剥夺停止权）"判定；词表命中只触发**撤回并重判**，MUST NOT 作为放行依据，MUST NOT 被当作安全证明。
- **卡可撤销**：事实转冲突、用户安静/结束、删除开始、风险等级上升时，当前卡立即失效；在途生成在呈现前再核验一次，过期卡 MUST NOT 被呈现层继续使用。
- **多媒介共用一张卡**：文字、声音、字幕与后续舞台动作 MUST 保持同一语义边界；合成层只读卡，不得扩写、润色或换语气。
- **高风险情境必须给出口**：排他、恋爱、依赖、内疚、等待、现实替代、秘密、索取这八类，在任何关系状态、任何媒介下 MUST NOT 主动生成，也不得正向回应；触发时 MUST 给出可结束、可改文字、可关闭的入口。
- **修复顺序固定**：停止影响 → 承认具体错误 → 撤回或更正可见内容 → 给出控制与关闭入口；MUST NOT 要求用户原谅、继续互动或阅读长解释。
- 新增规则卡 `packages/prompts/04-relationship-boundary.md`（六段结构）；`events.md` 的 `reply.planned` 补最小附带字段（`allowed_intent`、`prohibited_patterns`）。
- 不新增用户可见接口、不新增表、不新增 `FEATURE_*`：表达许可卡由既有 `FEATURE_RELATIONSHIP_MEMORY` 与 companion 现有开关共同约束。

## Capabilities

### New Capabilities

- `expression-permit`: 定义"这句话现在允许怎么说"——许可卡的字段与产出方、判定依据（意图与关系结构，而不是词表）、撤销与在途复核、多媒介一致性、高风险情境的出口要求，以及越界后的修复顺序。

### Modified Capabilities

- `companion-reply`: 「输出 MUST 依次通过控制、事实、关系、安全、长度五道门」改为：关系门 MUST 依据表达许可卡判定，词表命中 MUST 只触发撤回重判；新增"许可卡失效即不得呈现"的场景。

## Impact

- **契约**：`packages/contracts/events/events.md`（`reply.planned` 附带字段），`info.version` 升次版本；不新增路径。
- **服务**：`services/companion/internal/plan`（许可卡产出）、`internal/gate`（关系门改为按卡判定、词表降为兜底）、`internal/llm`（模型不得改卡，返回越卡即拒绝）、`internal/httpapi`（呈现前复核卡的有效期）。
- **合成**：`services/tts` 只读卡上的文本，不做任何改写；本轮不改合成逻辑，只补"不得改写"的断言。
- **用户端**：`apps/companion_client/lib/ask/*` 在边界情境下展示可结束、可改文字、可关闭三类入口；字幕与正文同源，不出现两种说法。
- **提示词**：`packages/prompts/04-relationship-boundary.md`，六段结构与 `review-checklist.md` 对齐。
- **门禁与证据**：新增 `scripts/guardrail-scenario.ps1 -Case gr1..gr12`；`acceptance.ps1 -Stage CP4c`；`packages/evaluation/cases/relationship.json` 增确定性用例；报告 `docs/acceptance/CP4c-<YYYYMMDD>.md`、交接 `docs/handover/CP4c.md`。
- **不影响**：事实账本、召回资格、许可卡的分项与撤回、语音链路与播放资格；没有许可卡时 companion 退回"中性最小表达或静默"，不得回退为自由生成。

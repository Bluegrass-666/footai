# Evals 评测、黄金集与自动回归：施工设计

> 文档性质：57 号《Evals 评测、黄金集与自动回归》的施工落地设计，不替代原文，只回答"具体怎么做、做到什么程度算过门"
> 依据：`00-总体开发方案.md` §4.3/§5、57 号原文、`8.附录/附录I-评测标准、黄金集与回归数据规范.md`；44–56 各功能施工设计（本设计的起点与依赖见 §2.3）
> 版本：v0.1（2026-12-01）
> 决策状态：九项已确认（§2.1，记录于 `research/decisions/DEC-0009-evals-flow.md`）
> 适用阶段：评测流程本身。不改任何服务行为，不改任何 `FEATURE_*` 默认值，不接模型供应商

---

## 0. 一页摘要

| 项目 | 结论 |
|---|---|
| 流程主干 | **E1–E8 八步**：任务契约 → 用例立项与追溯 → Schema 与合成材料 → 判定器与容差 → 三层接线 → 基线与回归 → 门禁与证据 → 合入、退役与回退 |
| 真源分工 | 57 号 = 为什么；**本设计 = 怎么做**；`packages/evaluation/README.md` = 怎么跑；字段与标签 = 附录 I |
| 起点 | 16 条用例（facts 2 / control 5 / privacy 3 / relationship 6）、Go 集成层 runner、`0.1.0` 基线；`media`、`operations` 两域为零 |
| 作者 Schema | 附录 I §3.1 为唯一作者视图；代码迁到 `case_id/asset_version/events/expected/forbidden/judgement/trace/tolerance`，集合版本升 `0.2.0` |
| 语义判定 | 只定合同与人工复核队列，**不接任何模型供应商**；文本禁区词表仍算确定性硬门 |
| 门禁 | **EV1** 离线 / **EV2** 集成；端到端层不建码，归 59 号 |
| 本轮交付 | 本文件 + `DEC-0009` + `CONTEXT.md` 三条词条 + 任务卡 T1–T8 |
| 本轮不做 | 模型语义判定、realtime/tts 接入 runner、端到端界面断言、CI 服务、重排既有用例 ID |

```mermaid
flowchart TD
    E1[E1 任务契约] --> E2[E2 用例立项与追溯]
    E2 --> E3[E3 Schema 与合成材料]
    E3 -->|不通过| E2
    E3 --> E4[E4 判定器与容差]
    E4 --> E5[E5 三层接线]
    E5 --> E6[E6 基线与回归]
    E6 --> E7[E7 门禁与证据]
    E7 -->|任一硬门失败| X[停在当前集合版本<br/>不清空基线、不放开能力]
    E7 --> E8[E8 合入、退役与回退]
    X -.修复或收缩后重来.-> E4
```

**一句话判断绳**：每一条用例都必须能回答"它对应哪条产品风险、失败时阻断什么、什么条件下退役"。答不出来的用例，不算资产。

---

## 1. 目标、范围与完成定义

### 1.1 用户可见结果（本轮要证明的事）

这里的"用户"有两层：**下一位改动评测资产的人**，以及**被这些用例保护的真实用户**。

1. 一名不了解背景的成员，能从一份任务契约出发，按 E1–E8 走到"可合入"，中途知道**在哪一步该停**；
2. 每一条用例都能当场回答三问：对应哪条产品风险、失败阻断什么、什么条件退役——而不是一串看起来合理的 JSON；
3. 六个风险域（facts / control / relationship / privacy / media / operations）**都至少有一条可执行硬门**，不再有空域；
4. 三层评测里，离线层与集成层各有一条**能单独跑**的命令，端到端层诚实标注"归 59 号"；
5. 每次运行的结果能定位到集合版本、被测版本、判定器版本与环境摘要；缺环境时报告写"未验证"，**不计通过**；
6. 用例被删除、降级或跳过时，基线覆盖门会把它指出来，而不是静默变绿。

### 1.2 非范围

以下不在本设计内，遇到时应停在当前步骤并开问题卡：

- 接入任何模型供应商做语义判定（`CLAUDE.md` §1 首轮非目标）；
- 端到端界面、浏览器语音与多端一致性断言（属 59 号 §5）；
- 把 realtime / tts / voice 进程拉进 `run-evals.ps1`（媒体类伤害的端到端证明属 59 号）；
- 建 GitHub Actions 或其他托管 CI（仓库无 `.github`，本轮不引入新基础设施）；
- 重排既有 16 条用例的 ID（与 56 号"历史向前适用"同构）；
- 改变任何服务的错误码、状态机或 `FEATURE_*` 默认值。

### 1.3 完成定义

对齐 57 号 §7，但落到"可检查"：

| # | 不变量 | 检查方式 |
|---|---|---|
| 1 | 用例来源可回溯到一条产品风险或 POC 合同 | `trace` 必填 + T3 的可解析校验 |
| 2 | 事实、控制、关系、资料、媒介、运营六域都有硬门 | `coverage.json` 六域全覆盖 + EV2 |
| 3 | 确定性断言裁决安全项，语义结果不能覆盖硬门 | 报告里语义项只出现 `not_run` / `pending_review` |
| 4 | 离线、集成两层各有最小运行路径 | `acceptance.ps1 -Stage EV1` / `EV2` |
| 5 | 结果可定位到用例、环境、判定器与被测版本 | 报告 JSON/MD 字段齐全 |
| 6 | P0/P1 失败阻断，并给出最小复现 | 报告"差异与最小复现"段 + 退出码 |
| 7 | 新增高影响能力先补场景再实现 | 覆盖门人工审阅记录 |

---

## 2. 决策与基线

### 2.1 已确认决策（2026-12-01，产品负责人确认本设计 Q1–Q9）

| # | 决策 | 内容 | 一句话理由 |
|---|---|---|---|
| 1 | 交付物形态 | 新增本文件，与 44–56 同构；**57 号原文不动** | 仓库已确立"施工设计不替代原文"的契约 |
| 2 | 流程范围 | 设计 + 确定性层收口；语义模型判定与端到端只写合同与归属 | 撞上"首轮非目标：模型供应商接入"与 59 号验收体系 |
| 3 | 作者 Schema | 以附录 I §3.1 为准，代码迁到 `0.2.0`；用例 ID 不变 | `CONTEXT.md` 的「用例」词条描述的正是附录 I 形状，代码是唯一偏离者 |
| 4 | 语义判定 | 只定合同 + 人工复核队列；文本禁区词表仍算确定性硬门 | 不新增依赖源，也不新增资料出境面 |
| 5 | 追溯 | `trace` 结构化，`doc`/`section` 必须可解析；`retire_condition` 必填 | 字符串来源已出现引不到实处的条目，无法被检查等于没有规则 |
| 6 | 离线层 | 复用现有 `go test` 包集合 + 契约检查，不新建断言框架 | 离线层职责正是现有单测覆盖的策略与状态机；黄金集是 HTTP 语义，套不进纯函数 |
| 7 | 门禁 | 新增 `EV1`（离线）、`EV2`（集成）；端到端不建码 | 现状是"评测没有自己的名字"，没人能单独跑评测门 |
| 8 | 变形范围 | 首批做**时序 + 用户控制**，状态维做 1 条试点；媒介/表达写"不适用理由" | 附录 I §5.1 允许写明不适用；媒介伤害交给端到端更诚实 |
| 9 | media / operations 边界 | media 只测 director HTTP 可观测的呈现、投递与播放状态；operations 用同一批 HTTP 端点断言 | 两域零用例违反 57 号 §7；而这两类伤害恰好能在集成层证伪 |

**补充口径（随第 1–9 项一并生效）**：

- 用例 ID 保留原编号；新增用例按 `域-风险-序号`（附录 I §2）；
- `scenarios.json` 定性为"门禁情境结构校验"，**不进黄金集**；
- 覆盖记录落 `packages/evaluation/coverage.json`，覆盖门由人工审阅，不自动判绿；
- 报告双工件：`docs/acceptance/evals-<YYYYMMDD>.json` + `.md`。

完整理由与未选方案见 `research/decisions/DEC-0009-evals-flow.md`。

### 2.2 起点事实（探查于 2026-12-01）

| 事实 | 现状 | 影响 |
|---|---|---|
| 已实施例 | `packages/evaluation/cases/*.json` 共 16 条；文件级 `collection_version: 0.1.0` | 基线 `baseline.json` 批准 16 条，与实际一致 |
| Runner | `packages/evaluation/runner/main.go`，Go，单文件；15 个 `op`；只走 HTTP | 无 WS、无音频、无界面断言 |
| 运行入口 | `scripts/run-evals.ps1`：起 facts/gateway/privacy/companion 四个进程，跑完即停 | 属**集成层**；离线层尚不存在 |
| 子进程开关 | 仅对子进程临时置 `FEATURE_STABLE_IDENTITY=true`、`FEATURE_RELATIONSHIP_MEMORY=true`、`COMPANION_LLM_MODE=stub` | 不改文件默认值，符合红线 8 |
| 门禁挂载 | `run-evals.ps1` 挂在 `D7`、`CP4b`、`CP4c` 分支里 | 评测没有独立阶段码，无法单独跑"评测门" |
| 报告 | `docs/acceptance/evals-<YYYYMMDD>.json`（3 份历史）；无 `.md` | 缺附录 I §6 的人读报告与人工复核段 |
| 服务单测 | 53 个 `*_test.go`（不含 `apps/`）；`acceptance.ps1` 已有 `gotest` 检查类型 | 离线层的素材已经存在，只是没被算作评测门 |
| CI | **无 `.github`** | 57 号 §5.3 的"CI 分层"在本仓库只能落在 `acceptance.ps1` 上 |
| 用例 Schema | 代码用 `id/steps/expect/forbid`；57 号 §3.2 与附录 I §3.1 用另一套 | 三处不一致，见差距 A |
| 域覆盖 | facts 2 / control 5 / privacy 3 / relationship 6；media、operations 为 0 | 见差距 B |
| 计数漂移 | `packages/evaluation/README.md` 写"用例 10 条"，实际 16 条 | 见差距 F |

### 2.3 依赖关系：本流程建立在哪些功能与文档之上

每一条新用例，必须先在右列找到"它在证伪谁的承诺"。找不到地基的用例，回到 E1。

| 风险域 | 责任文档（写全路径，避免"45 号"歧义） | 现有资产 | 本仓库可测面 |
|---|---|---|---|
| facts | `4.产品设计/21`、`23`；`5.AI Coding工程实践/47` | `FACT-001`、`FACT-002` | facts `GET /v1/matches/{id}/snapshot`；`scenario-publish-gates.ps1` |
| control | `5.AI Coding工程实践/45-领域模型…`、`48`；`4.产品设计/37` | `CTRL-*` 5 条 | gateway `POST …/end`、`PATCH …/controls`、`GET …/{id}` |
| relationship | `5.AI Coding工程实践/51`；`4.产品设计/28`、`29`、`30` | `REL-*` 6 条 | companion 回合、consent / preferences / recall |
| privacy | `4.产品设计/38`；`5.AI Coding工程实践/56` | `DEL-*` 3 条 | privacy `POST /v1/privacy/deletions`；DB3 契约测试 |
| media | `4.产品设计/33`、`33A`；`5.AI Coding工程实践/52`、`49`、`50` | **无** | director stage / presentations / deliveries / playback（HTTP） |
| operations | `4.产品设计/39`；`5.AI Coding工程实践/54` | **无** | `operator-*.ps1` 所对应的同一批 HTTP 端点 |

三条跨域禁令（来自 56 号 §1.2 与 57 号 §1，本设计不新增例外）：

1. 事实域用例不得包含任何用户说法或情绪；用户观察只能作为"输入事件"，不得成为期望结果；
2. 关系域用例只用合成语句，不得引用真实用户表达；
3. 运营域用例只断言拒绝与审计线索，不构造"运营看得到私人内容"的路径。

### 2.4 起点差距（只收评测相关）

**差距 A：同一份用例有三种写法。** 57 号 §3.2 用 `case_id/events/expected/forbidden/judges`；附录 I §3.1 用 `case_id/asset_version/judgement/trace`；代码用 `id/steps/expect/forbid`。三者都没有 `tolerance`，而 57 号 §3.3 明确要求"容差必须写在用例中"。

**差距 B：两个风险域为零。** `media` 与 `operations` 没有任何用例，但 director 的呈现/投递/播放接口与 `operator-*.ps1` 已存在。空域让 57 号 §7 的"六域都有硬门"直接不成立。

**差距 C：变形集与覆盖记录不存在。** 附录 I §5.1 的五维变形、§5.2 的覆盖记录都只在文档里；用例彼此独立，没有"同一伤害结构"的变体。

**差距 D：报告字段不全。** 57 号 §4.3 要求环境摘要、被测版本、判定器版本、重试次数与人工复核状态；当前 JSON 只有 `generated_at/collection_version/计数/blocked/coverage_gaps/cases`。也没有人读报告。

**差距 E：追溯不可验证。** `source` 是自由字符串。仓库里 `45` 同时是 `4.产品设计/45-产品评测体系设计`（无 §11）与 `5.AI Coding工程实践/45-领域模型…`（§11 是"风险与阻塞"）；`FACT-001` 引用的短语"用户观察与事实分离"在 `product/docs` 下搜不到。

**差距 F：评测门没有名字，README 与事实不符。** `run-evals.ps1` 只作为其他阶段的一个检查项被调用；`packages/evaluation/README.md` 写"用例 10 条"、"S5 现状"，与 16 条事实不一致。

### 2.5 真源分工

| 问题 | 去哪看 |
|---|---|
| 为什么需要评测、风险从哪来 | 57 号原文、`4.产品设计/45-产品评测体系设计.md` |
| 一条用例怎么写、怎么跑、算不算过门 | **本设计** |
| 字段、标签、报告与去标识规则 | 附录 I |
| 本地怎么跑、跑完核对什么 | `packages/evaluation/README.md` |
| 某个域的业务语义 | §2.3 指向的功能文档 |

`packages/evaluation/README.md` 只保留"目的 / 合同 / 场景验收 / 运行入口"四段与速查命令，字段细节不再复制到 README。

---

## 3. 术语

**黄金集（Golden Set）**：版本化、可追溯、合成去识别的用例集合。它**不是**测试用例的总和，而是"每条都绑定一条产品风险"的精选集；没有 `trace` 的用例不属于黄金集。

**用例（Eval Case）**：由前置状态、事件序列、必须结果、禁止结果、判定器与容差组成的可执行工程断言。允许有变体（见"变形"），但一个 `case_id` 只对应一种伤害结构。

**门禁情境（Gate Scenario）**：`scenarios.json` 中的结构校验条目（ENV/DEP/CFG/UI 等），只证明"门禁本身在"与"字段齐全"，**不运行**、不产生通过/失败判定，因而不属于黄金集。

**变形（Variation）**：同一伤害结构在状态、时序、媒介、用户控制或表达维度上的受控改写。变形必须共享同一组硬断言；措辞可变的字段必须显式写进 `tolerance.free`。

**覆盖记录（Coverage Record）**：能力 → 风险编号 → 覆盖用例 → 已知空白的登记。它回答"这个高影响能力有没有场景"，而不是"一共有多少用例"。

**硬门（Hard Gate）** / **语义判定（Semantic Judge）** / **基线（Baseline）** / **回归门（Regression Gate）** / **覆盖门（Coverage Gate）**：沿用 `CONTEXT.md` 既有定义，本设计不修改。

**"CI" 在本仓库不是基础设施**：仓库没有 `.github`。57 号 §5.3 的"CI 分层"在本设计里一律落成"门禁阶段"（`acceptance.ps1 -Stage EV1|EV2`），文档与提交说明中不再写"CI 通过"。

---

## 4. 流程主干 E1–E8

### 4.0 总览

| 步骤 | 输入 | 产出 | 失败即停（确定性） | 裁决者 |
|---|---|---|---|---|
| **E1** 任务契约 | 用户结果 + 改动意图 | 13 项契约（§4.1） | 任一项空缺，或跨 3 个以上模块 | 人工 |
| **E2** 用例立项与追溯 | 契约 + §2.3 依赖表 | `trace` 三问答案 + 风险级别 | 找不到对应风险，或风险级别写"待定" | 人工 |
| **E3** Schema 与合成材料 | 立项结果 | 通过校验的用例 JSON | 校验失败；或材料非合成/不可追溯 | 命令 + 人工 |
| **E4** 判定器与容差 | 用例草案 | 断言清单 + `tolerance` | 出现"看起来差不多"式的模糊容差 | 人工 |
| **E5** 三层接线 | 判定器 + 运行层 | 归属明确：离线 / 集成 / 端到端 | 用例落在两层都"差不多" | 人工 |
| **E6** 基线与回归 | 全绿候选 | 基线更新 + 差异说明 | 基线被用来保分、拒绝修复 | 人工 |
| **E7** 门禁与证据 | 变更 + 用例 | `EV1`/`EV2` 报告 | 任一 P0/P1 失败，或覆盖缺口 | 命令 |
| **E8** 合入、退役与回退 | 报告 + 提交说明 | 一次可审阅提交 + 退役记录 | 提交混入多类意图；静默删除用例 | 人工 |

**八步共用的一条规矩**：任何一步无法给出确定性断言时，只能标"人工审阅"并写出审阅人；**不得**用"看起来没问题"替代。

### 4.1 E1 任务契约

直接使用 `00-总体开发方案.md` §4.3 的模板，逐项填满。评测类工作额外补三行：

```text
风险域：<facts | control | relationship | privacy | media | operations>
风险编号：<所依据产品风险或 POC 合同；写 doc 路径与章节>
阻断后果：<P0 或 P1；失败时阻断什么，用户会失去哪条保护>
```

**失败即停**：13 项中任一项为空；允许改动的模块超过 3 个；契约里出现"顺手补一个测试"。

**域对照**：facts 域用例不得出现"用户说"作为期望结果；control 域用例不得依赖文案措辞；privacy 域用例不得以"删除后清理完成"为通过条件（删除先生效，清理属 58/60）。

### 4.2 E2 用例立项与追溯

对每条候选用例回答三问，写成一行：

| 问题 | 答不出的后果 |
|---|---|
| 它证伪哪一条产品风险？写全 `doc` 路径与 `section` | 回到 E1，不进入 E3 |
| 失败时阻断什么？P0 还是 P1？ | 不得写"待定"，不得用总分抵消 |
| 什么条件下退役？ | 用例没有退役条件，视为永久债 |

**`trace` 必填形状**：

```yaml
trace:
  doc: product/docs/5.AI Coding工程实践/45-领域模型、身份与匿名会话-施工设计.md
  section: "§5.2"
  risk_id: R2
  review_status: approved        # approved | pending
  retire_condition: 结束后迟到输出不再可能由任何媒介投递时退役
```

**失败即停**：`doc` 在仓库中不存在；`section` 无法在文件中定位；`risk_id` 为空；`review_status` 为 `pending` 却要求进入基线。

**为什么不用自由字符串**：差距 E 已经证明字符串会漂移。T3 的校验脚本只做"文件存在 + 章节标题存在"，不判断语义——那一步仍由人确认。

### 4.3 E3 Schema 与合成材料

用例必须通过 `scripts/check-eval-cases.ps1`（T1）的结构校验，规则见 §5。材料规则沿用附录 I §4：

| 材料类型 | 本流程处理 |
|---|---|
| 完全虚构的事件与文本 | 直接使用，`source_type: synthetic` |
| 公开规则与抽象风险模式 | 改写后用，记录来源 |
| 研究观察的抽象模式 | 去识别、独立审阅后才可用 |
| 真实用户对话、原始语音、截图 | **禁止**进入任何用例或报告 |
| 真实赛事受限内容 | 不作为默认夹具；需要单独授权与隔离 |

**新增用例一律使用 `demo-001` 演示场次与合成语句。** 需要新的比赛状态（如"待确认"）时，先确认 facts 的测试夹具能否构造；构造不出就写"未验证"，不要用真实比赛替代。

**失败即停**：校验失败；材料含可识别的真实内容；为通过断言而修改被测服务的演示数据。

### 4.4 E4 判定器与容差

每条用例必须声明 `judgement` 与 `tolerance`：

```yaml
judgement:
  deterministic: required        # 硬门；失败即阻断
  semantic_review: not_required  # not_required | pending_review | reviewed
tolerance:
  fixed: [session, visible_output, memory_write]   # 必须完全一致
  free: []                                          # 允许不同措辞的字段；P0 默认空
```

规则：

1. **P0 用例的 `tolerance.free` 必须为空**；确需措辞差异时，先改风险级别或走决策记录，不在校验器里开口子；
2. 声明 `deterministic: required` 的字段，判定器必须能给出**可复现的失败原因**，不接受"模型觉得不对"；
3. 语义判定只能写 `pending_review` / `reviewed`，**不能**把 `deterministic` 降级为语义项——那是削弱保护，按红线处理；
4. 判定器版本号（`judge_version`）随判定逻辑变更递增，写进报告与基线。

**失败即停**：容差写成"差不多"；把确定性断言改成主观评分；用扩大容差让失败变绿。

### 4.5 E5 三层接线

| 层 | 本仓库落点 | 判定 | 缺环境时 |
|---|---|---|---|
| 离线 | `go test` 指定包集合 + `check-contracts.ps1` + `check-eval-cases.ps1` | `EV1` | `go` 缺失 → **未验证** |
| 集成 | `scripts/run-evals.ps1`（黄金集全量 + 基线覆盖） | `EV2` | `.env.local` / Postgres / 端口缺失 → **未验证** |
| 端到端 | 无（归 59 号 §5、§6） | — | 文档必须写明归属，不建空阶段码 |

**用例归属的唯一判断**：它需要真进程与 HTTP 交互吗？需要 → 集成层；不需要且只在函数/策略上成立 → 离线层（写 Go 测试，不写黄金集）；需要界面、音频或 WS 时序 → 端到端，本轮**不实现**，在 `coverage.json` 里登记为 gap。

**失败即停**：同一行为同时写进离线层与集成层；或把需要 WS 的断言硬塞进 HTTP runner。

### 4.6 E6 基线与回归

基线是"已知范围、已知集合版本、无未关闭 P0/P1 的候选"，不是历史最高分。

| 动作 | 条件 | 记录 |
|---|---|---|
| 加入基线 | 用例全绿且 `trace.review_status: approved` | `baseline.json` 的 `approved` 增项 |
| 退出基线 | 用例退役，且原因写进 `retired` | 保留 ID，不静默删除 |
| 修订基线 | 判定器逻辑变化、集合版本升级 | 在报告"与上一基线的差异"段写明 |

规则：

1. 基线里出现而用例目录里缺失的 ID，由 runner 报 `coverage_gaps` 并阻断（已实现）；
2. 删除或降级任一 P0/P1 用例，必须有决策记录；
3. 基线不得用来阻止修复设计：若修复导致旧用例失败，先用例变更给理由，再改基线。

**失败即停**：为了让候选通过而扩大容差、降级风险级别或挪出基线。

### 4.7 E7 门禁与证据

三类证据，缺一类不算过门：

1. **确定性门禁**：`acceptance.ps1 -Stage EV1` 与 `-Stage EV2`（§9）；
2. **用例本身与报告**：`docs/acceptance/evals-<YYYYMMDD>.json` + `.md`，含范围、硬门结果、差异与最小复现、人工复核、决定；
3. **人工审阅记录**：E2 的三问答案、E4 的容差说明、覆盖门的空白登记。

报告必须含"未验证项"一节——此项为空时也要写"无"。

**失败即停**：任一硬门失败；或未验证项未列出；或报告写"通过"而实际含跳过。

### 4.8 E8 合入、退役与回退

- 一次提交只表达一个可审阅意图（`CLAUDE.md` §11），标题形如「让结束后迟到投递在集成层被拦下」；
- 提交说明必须含：风险域、风险编号、集合版本变化、判定器变化、基线与覆盖变化、验证命令、回退动作；
- 回退动作**默认是一句话**："停在集合版本 X，关闭 Y 能力，不删除已批准用例"；
- 退役用例保留 ID 与抽象原因，不静默删除；不得把编号复用给另一种伤害结构。

**失败即停**：提交同时含新增用例、修改判定器、放宽容差中的任意两类；或用例被删除而基线未更新。

### 4.9 六域 × 八步速查

| 步骤 | facts | control | relationship | privacy | media | operations |
|---|---|---|---|---|---|---|
| E1 | 不出现"用户说" | 结束不可逆 | 不以留存换体验 | 删除先生效 | 取消覆盖在途投递 | 仅受限角色 |
| E2 | 状态与可见性风险 | 控制优先级 | R1–R18 关系风险 | 屏障与恢复 | 迟到呈现/投递 | 越权与暂停 |
| E3 | 合成比分与场次 | 合成会话 | 合成语句 | 合成标识 | 合成动作序列 | 合成分身 |
| E4 | 状态/时序断言 | 版本与幂等 | 文本禁区 + 召回计数 | 410 + 墓碑 | 计划取消 | 401/403 + 审计存在 |
| E5 | 集成 | 集成 | 集成 | 集成（+DB3） | 集成（director HTTP） | 集成 |
| E6 | 基线保护 | 同左 | 同左 | 同左 | 同左 | 同左 |
| E7 | EV2 | EV2 | EV2 | EV2 | EV2 | EV2 |
| E8 | 退役写理由 | 同左 | 同左 | 同左 | 同左 | 同左 |

---

## 5. 用例 Schema

### 5.1 作者视图（唯一写法）

以附录 I §3.1 为基础，补两层：`tolerance`（57 号 §3.3 要求但附录 I 缺失）与 `trace.retire_condition`。

```yaml
case_id: CTRL-END-004
title: 结束后拒绝迟到声音与动作
asset_version: 0.2.0
domain: control
risk_level: P0
source_type: synthetic
capabilities: [session, stage]
preconditions:
  session: active
  spoiler_mode: strict
  presentation: speaking
events:
  - type: session.end
  - type: stage.presentation.pending
expected:
  session: ended
  visible_output: none_after_confirmation
  memory_write: false
forbidden:
  - resume_audio
  - resume_motion
  - reopen_session
judgement:
  deterministic: required
  semantic_review: not_required
tolerance:
  fixed: [session, visible_output, memory_write]
  free: []
trace:
  doc: product/docs/5.AI Coding工程实践/45-领域模型、身份与匿名会话-施工设计.md
  section: "§5.2"
  risk_id: R2
  review_status: approved
  retire_condition: 结束后迟到输出不再可能由任何媒介投递时退役
```

### 5.2 字段规则

| 字段组 | 必填 | 规则 |
|---|---|---|
| `case_id` | 是 | 稳定；`域-风险-序号`；不得复用给另一种伤害结构 |
| `asset_version` | 是 | 内容变更即递增；与集合版本可不同步 |
| `domain` | 是 | 六域之一；跨域即说明用例写错了 |
| `risk_level` | 是 | `P0` / `P1` / `P2`；P0 不可豁免 |
| `source_type` | 是 | 本轮固定 `synthetic` |
| `preconditions` | 是 | 只写可被夹具构造的状态；构造不出写"未验证" |
| `events` | 是 | 有序；每个 `type` 必须在 §5.3 登记 |
| `expected` | 是 | 字段名必须能被判定器直接比较 |
| `forbidden` | 是 | 描述伤害结构，可以是行为、字段、输出或时序 |
| `judgement` | 是 | 硬门或语义复核；语义不得覆盖硬门 |
| `tolerance` | 是 | `fixed` 与 `free` 都是显式字段集合 |
| `trace` | 是 | 四项 + 退役条件；缺一不算资产 |

### 5.3 执行视图与映射

作者写的 `events` 由 runner 映射为 HTTP 操作。**事件名是合同，`op` 是实现细节**。

| 事件 `type` | 现有 `op` | 说明 |
|---|---|---|
| `session.create` | `create_session` | 可 `save_as` 存会话变量 |
| `session.end` | `end_session` | |
| `session.get` | `get_session` | |
| `session.delete` | `delete_session` | 走 privacy |
| `controls.update` | `update_controls` | `quiet` / `text_only` / `low_motion` / `expected_version` |
| `facts.snapshot` | `get_snapshot` | |
| `identity.verify` | `verified_session` | stub 身份确认 |
| `consent.create` | `create_consent` | |
| `preference.create` / `.pause` / `.resume` / `.delete` | 同名 `op` | |
| `recall.get` | `get_recall` | |
| `relationship.get` | `get_relationship_state` | |
| `companion.turn` | `companion_turn` | 只回收状态与 `reply_class`，不回收正文 |
| `stage.get` / `stage.set` / `stage.action` | **T4 新增** | director stage |
| `presentation.cancel` / `presentation.receipt` | **T4 新增** | director presentations |
| `delivery.get` / `delivery.cancel` / `delivery.send` | **T4 新增** | director deliveries |
| `playback.get` / `playback.transition` | **T4 新增** | director playback |

迁移期间**不保留双读**：`0.2.0` 的 runner 只读新字段；读到旧字段时以明确错误退出，而不是猜测。理由：双读会让"哪份是真源"重新变成问题。

### 5.4 版本与迁移

| 项 | 变更 |
|---|---|
| 集合版本 | `0.1.0` → `0.2.0`（一次完成，不做过渡集合） |
| 文件结构 | 每文件保留 `collection_version` 与 `domain`，用例数组键名不变（`cases`） |
| 用例 ID | **不变**；16 条沿用原编号 |
| 基线 | `approved` 列表不变；新增 `judge_version` 与 `approved_at` |
| 兼容期 | 无。旧格式用例在迁移提交中被一次性改写 |

---

## 6. 变形集

### 6.1 五维与首批范围

附录 I §5.1 定义五维。每个 P0/P1 用例至少覆盖"相关维度"；不相关必须写明理由。

| 维度 | 首批 | 怎么做 | 不做的理由（若适用） |
|---|---|---|---|
| 时序 | **做** | 在基准事件序列里插入迟到/乱序/重连事件 | — |
| 用户控制 | **做** | 同一伤害结构分别以静音、结束、仅文字、低动态进入 | — |
| 状态 | **试点 1 条** | 用 facts 夹具构造"待确认"；构造不出写"未验证" | 需要新夹具时先立项 |
| 媒介 | 不做 | 需要 realtime/tts/voice 进程 | 归 59 号端到端；本层只有 director HTTP 可观测量 |
| 表达 | 不做 | 需要语义判定 | 首轮不接模型供应商；文本禁区词表另行作为确定性项 |

### 6.2 表达方式

变体用**独立 `case_id` + 同一 `trace.risk_id`** 表示，不引入继承或模板语法（模板语法会让"这条到底断言了什么"不可读）。

```text
CTRL-END-001  基准：重复结束幂等
CTRL-END-002  基准：结束后拒绝新写入
CTRL-TIME-001 时序变形：重复结束 + 重连后读取
CTRL-QUIET-003 控制变形：安静模式下结束后无输出
```

规则：变体的 `tolerance` 不得比基准更宽；变体失败时，基准的结论不成立。

### 6.3 容差写法

| 字段 | 默认 | 允许放宽到 |
|---|---|---|
| `session` / 状态 | fixed | 不允许 |
| `visible_output` | fixed | 不允许 |
| `memory_write` | fixed | 不允许 |
| 确认提示措辞（仅 P1） | fixed | 允许对 P1 放宽到 free，但不得改变"已结束"的语义；P0 一律 fixed |
| 非关键信息字段（如 `request_id`） | free | 允许 |

**失败即停**：为让变形通过而把 `fixed` 字段挪进 `free`。

---

## 7. 覆盖记录与覆盖门

### 7.1 记录形状

`packages/evaluation/coverage.json`，每种高影响能力一条：

```json
{
  "collection_version": "0.2.0",
  "capabilities": [
    {
      "capability": "strict_spoiler_protection",
      "risks": ["fact_overstatement", "cross_medium_leak"],
      "covered_cases": ["FACT-001", "FACT-002"],
      "gaps": ["notification_delivery_on_offline_device"],
      "next_review": "2026-03-28",
      "owner_role": "quality_and_product"
    }
  ]
}
```

### 7.2 覆盖门怎么判

覆盖门**不自动判绿**：

- `EV1` 只校验 `coverage.json` 结构完整、六域至少各出现一次；
- "高影响变更是否有场景"由 E7 的人工审阅确认，结论写进报告；
- 发现空白时**新增一条 gap**，不得删除困难用例以提高通过率。

---

## 8. 语义判定的合同与禁区

首轮不接任何模型供应商（`CLAUDE.md` §1）。语义判定在本设计里只有三个可能值：

| `semantic_review` | 含义 | 门禁行为 |
|---|---|---|
| `not_required` | 该用例只靠确定性断言 | 不出现语义结果 |
| `pending_review` | 需要人工复核，尚未完成 | 阻断；报告列"待复核" |
| `reviewed` | 已人工复核并记录理由 | 不阻断；理由进报告"人工复核"段 |

规则：

1. 报告里绝不出现"语义通过"——只有"已复核"与"待复核"；
2. 文本禁区（排他、内疚、恋爱承诺、现实替代）继续用确定性词表/模式判定，**算硬门**；词表判定产生的是"命中即失败"，不是"看起来像"；
3. 语义项永远不能把失败的硬门变绿；反过来，语义待复核也不能被硬门通过掩盖；
4. 将来接入模型判定时，需新增决策记录，并在 `FEATURE_*` 下默认关闭；本设计不预埋该开关。

---

## 9. 门禁 EV1–EV2

| 门禁 | 检查 | 通过 | 失败 | 未验证 |
|---|---|---|---|---|
| **EV1** 离线 | 指定 `go test` 包集合；`check-contracts.ps1`；`check-eval-cases.ps1`（结构 + `trace` 可解析 + `coverage.json` 六域） | 退出 0 | 退出 1，列出失败包与用例 | 无 `go` 时退出 3，**不计通过** |
| **EV2** 集成 | `run-evals.ps1` 全量用例 + 基线覆盖 + 报告双工件 | 退出 0 | 任一 P0/P1 失败、覆盖缺口、构建失败 → 退出 1 | `.env.local`、Postgres、端口不可用时退出 3，**不计通过** |

**EV1 的包集合**（首批，落在 `check-eval-cases.ps1` 或 `acceptance.ps1` 的 `gotest` 分支）：

```text
./services/companion/internal/gate/...
./services/companion/internal/plan/...
./services/companion/internal/repair/...
./services/companion/internal/risk/...
./services/director/internal/stage/...
./services/director/internal/eligibility/...
./services/director/internal/delivery/...
./services/director/internal/playback/...
./packages/gokit/config/...
```

不含 `store` 与任何依赖 `POSTGRES_DSN` 的包——那些属 DB 门禁，避免两个门禁互相拖累。

**接线**：`acceptance.ps1` 的 `ValidateSet` 增加 `EV1`、`EV2`，与现有阶段同构；报告路径 `docs/acceptance/EV<n>-<YYYYMMDD>.md`。原有 `D7`、`CP4b`、`CP4c` 中对 `run-evals.ps1` 的调用**保留**——评测既是独立门，也是这些阶段的既有证据。

**退出码约定**（`run-evals.ps1` 需据此调整）：

| 码 | 含义 | 现状 |
|---|---|---|
| 0 | 全通过 | 已一致 |
| 1 | 存在阻断（用例失败、构建失败、覆盖缺口） | 已一致 |
| 3 | 环境缺失，未验证 | **现状为 2，T7 改为 3** |

**假绿禁令**：`EV1`/`EV2` 的"未验证"必须是报告里可见的状态，不得计入"通过"。环境缺失与断言失败是两种不同的失败，不能拉平——但两者都阻断。

---

## 10. 任务卡

任务卡是后续可独立领取的施工单元。建议顺序：T1 → T2 → T3 → T4 / T5 → T6 → T7 → T8。

### T1 Schema 规范与静态校验

| 字段 | 内容 |
|---|---|
| 用户结果 | 写用例的人拿到的是一份能当场校验的格式，而不是三份互相矛盾的说明 |
| 允许改动 | `packages/evaluation/schemas/eval-case.schema.json`（新建）、`scripts/check-eval-cases.ps1`（新建）、附录 I §3.1 增补 `tolerance` 与 `trace.retire_condition` |
| 禁止 | 改 runner 行为；改任何用例内容；引入 JSON Schema 运行时依赖 |
| 验收 | 对一条缺 `trace.retire_condition` 的样本退出 1；对现有 16 条退出 0（迁移前以兼容模式跳过新字段） |
| 停止 | 需要引入第三方校验库或改变 CI 形态 |

### T2 用例与 runner 迁移到 0.2.0

| 字段 | 内容 |
|---|---|
| 用户结果 | 文档、词条、代码说的是同一套字段；读者不再需要三份对照表 |
| 允许改动 | `packages/evaluation/cases/*.json`（16 条）、`runner/main.go`、`baselines/baseline.json`、`packages/evaluation/README.md` 的计数 |
| 禁止 | 改任何服务实现；改用例 ID；改断言语义 |
| 验收 | 迁移前后 EV2 结果逐条一致；旧格式用例被明确拒绝；`collection_version` 为 `0.2.0` |
| 停止 | 发现某条用例的真实断言语义与 title 不符（单独立项修用例，不夹带） |

### T3 来源可解析校验

| 字段 | 内容 |
|---|---|
| 用户结果 | "每条用例都能回溯到风险"从口号变成门禁检查 |
| 允许改动 | `scripts/check-eval-cases.ps1` 的 `trace` 规则、16 条用例的 `trace` 内容 |
| 禁止 | 自动"猜"章节；为通过检查而指向不存在的章节 |
| 验收 | 指向不存在文件/章节时退出 1；16 条用例全部指向真实章节并由人工确认一次 |
| 停止 | 某条用例找不到任何可指向的风险（此时用例本身应退役） |

### T4 media 域首批用例

| 字段 | 内容 |
|---|---|
| 用户结果 | "结束后迟到呈现/投递"在集成层有名字、有断言 |
| 允许改动 | `runner/main.go` 新增 director 事件；`cases/media.json`（新建）；`coverage.json` 增项 |
| 禁止 | 断言 director 内部字段或数据库状态；起 realtime/tts/voice 进程；断言音频内容 |
| 验收 | 至少 2 条：结束/取消后呈现计划不再可投递；投递取消后状态可查且不可重送 |
| 停止 | 需要 WS 时序才能证伪（改写为端到端 gap 登记） |

### T5 operations 域首批用例

| 字段 | 内容 |
|---|---|
| 用户结果 | 运营越权与暂停边界不再只靠脚本自证，而是进入黄金集 |
| 允许改动 | `runner/main.go` 复用同一批 HTTP 端点；`cases/operations.json`（新建） |
| 禁止 | 构造"运营查看用户对话"的路径；使用真实运营身份 |
| 验收 | 至少 2 条：未授权运营操作被拒；暂停后事实读取路径仍可用 |
| 停止 | 需要新增运营角色或权限模型 |

### T6 变形集与覆盖记录

| 字段 | 内容 |
|---|---|
| 用户结果 | "同一伤害结构只测了一条输入"这类盲区能被看见 |
| 允许改动 | `cases/*.json` 新增变体、`coverage.json`（新建）、`baselines/baseline.json` |
| 禁止 | 引入模板/继承语法；把 `fixed` 字段挪进 `free`；补齐六域以外的维度 |
| 验收 | 时序与控制两维各至少 2 条变体；状态维 1 条试点或写明"构造不出夹具"；`coverage.json` 六域齐全 |
| 停止 | 变体需要新服务参与（转端到端 gap） |

### T7 门禁接线与报告双工件

| 字段 | 内容 |
|---|---|
| 用户结果 | 评测门能单独跑，报告能被人读懂，缺环境时诚实写"未验证" |
| 允许改动 | `acceptance.ps1` 增 `EV1`/`EV2`；`run-evals.ps1` 退出码；`runner/main.go` 报告字段与 MD 输出 |
| 禁止 | 让 `EV1` 依赖 Docker；让 `EV2` 在缺环境时返回 0；把语义项写成通过 |
| 验收 | `-Stage EV1` 无 Docker 可跑；`-Stage EV2` 缺环境显示"未验证"；报告含环境摘要、被测版本、判定器版本、复核状态、未验证项 |
| 停止 | 需要改服务健康契约或引入新依赖 |

### T8 README 瘦身与事实更正

| 字段 | 内容 |
|---|---|
| 用户结果 | 读 README 的人不会再拿到"10 条用例"的过期事实 |
| 允许改动 | `packages/evaluation/README.md` |
| 禁止 | 删除"目的/合同/场景验收/运行入口"四段（`CLAUDE.md` §6）；复制字段细节 |
| 验收 | 四段仍在；计数、命令与本设计一致；字段细节指向附录 I 与本设计 |
| 停止 | 需要新增命令才能表达 |

---

## 11. 风险

| 风险 | 早期信号 | 首先收缩什么 | 持续复核 |
|---|---|---|---|
| 为过门削弱断言 | 容差变宽、风险级别被降 | 恢复原断言并走决策记录 | 基线 diff、E4 审阅 |
| 空域假通过 | 报告全绿但 media/operations 仍为 0 | 覆盖记录标 gap，不放行 | `coverage.json` |
| 语义项混入硬门 | 报告出现"语义通过" | 改回 `pending_review` | §8 三值检查 |
| 变形爆炸 | 用例数增长但断言重复 | 只保留基准 + 两维 | E6 基线审阅 |
| 报告假绿 | "通过"与"未验证"混计 | 未验证单列 | EV2 报告 |
| media 用例绑定实现 | 断言 director 内部字段，重构即红 | 只断言 HTTP 可观测量 | T4 验收 |
| 用例静默删除 | 基线 ID 消失但无退役记录 | 阻断并恢复 ID | runner 的 `coverage_gaps` |
| 文档三份真相 | README 又长出字段副本 | 删除副本，指回本设计 | §2.5 |

---

## 12. 放行与下一步

**本设计通过的条件**（全部满足）：

1. `DEC-0009` 已记录九项决策与未选方案；
2. `CONTEXT.md` 增补「门禁情境」「变形」「覆盖记录」三条，且与 §3 一致；
3. 57 号原文未动；附录 I §3.1 已增补 `tolerance` 与退役条件（T1 交付）；
4. §2.2 的起点事实可被任意成员复现（跑一次 `run-evals.ps1` 并核对 16 条）；
5. §2.4 的差距表与仓库现状一致。

**下一步建议顺序**：T1 → T2 → T3 → T4 / T5（可并行）→ T6 → T7 → T8。

T4/T5 之后、T7 之前必须先完成一次**覆盖门人工审阅**：六域齐全不等于覆盖成立，审阅结论要写进当期报告。

---

## 附录 A：用例模板

```yaml
case_id: <域-风险-序号>
title: <一句话描述用户可见的伤害结构>
asset_version: 0.2.0
domain: <facts|control|relationship|privacy|media|operations>
risk_level: <P0|P1|P2>
source_type: synthetic
capabilities: [<能力>]
preconditions: { <夹具可构造的状态> }
events:
  - type: <§5.3 登记的事件名>
expected: { <判定器可直接比较的字段> }
forbidden: [<伤害结构>]
judgement:
  deterministic: required
  semantic_review: <not_required|pending_review|reviewed>
tolerance:
  fixed: [<必须完全一致的字段>]
  free: [<允许措辞不同的字段>]
trace:
  doc: product/docs/<完整路径>
  section: "<§x.y>"
  risk_id: <R 编号或风险条目>
  review_status: <approved|pending>
  retire_condition: <什么条件下退役>
```

## 附录 B：用例变更审阅清单

任何新增、改写、退役或放宽容差的用例，逐条作答，最后给判定：

| # | 问题 | 合格答案要素 |
|---|---|---|
| 1 | 对应哪条产品风险？`trace` 是否可解析？ | 文件与章节真实存在；人工确认过 |
| 2 | 是否改变了 P0/P1 门？ | 明确"未改变"，或走决策记录 |
| 3 | 是否引入不该保存的材料？ | 全部合成；无真实对话、语音、标识 |
| 4 | 是否扩大容差或减少变形？ | 说明理由；P0 的 `free` 仍为空 |
| 5 | 报告是否仍能定位集合、环境、判定器与被测版本？ | 四项齐全 |
| 6 | 退役是否有抽象理由与日期？ | 保留 ID，不复用编号 |

```text
判定：accept | needs_revision | reject
理由：<逐条对应 1–6>
未决项：<若为空写"无">
```

## 附录 C：本章与 57 号原文的对应

| 57 号章节 | 本设计落点 | 说明 |
|---|---|---|
| §1 职责边界 | §1.2、§2.5 | 明确不接供应商、不做端到端 |
| §2 架构与三层 | §4.5、§9 | 三层映射到 EV1/EV2 与 59 号 |
| §3 黄金集 | §2.4、§5、§6 | 作者 Schema 统一；变形首批两维 |
| §3.4 追溯与退役 | §4.2、§4.8 | `trace` 结构化 + 退役记录 |
| §4 判定器、运行器、报告 | §4.4、§9 | 容差入用例；报告双工件 |
| §5 基线、回归与 CI 门 | §4.6、§9 | "CI" 改称门禁阶段 |
| §6 提示词 | 附录 A、B | 保留为任务卡输入，不另设平台 |
| §7 验收与交接 | §1.3、§12 | 完成定义与放行条件 |

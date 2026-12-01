# Tasks

## 1. Schema 定义与校验器

- [x] 1.1 新建 `packages/evaluation/schemas/eval-case.schema.json`：列出 14 个作者字段的类型、枚举（`domain`、`risk_level`、`source_type`、`judgement.semantic_review`）与 `tolerance` 形状；验证：文件可被 JSON 解析，字段清单与设计 D1 逐项一致。
- [x] 1.2 新建 `scripts/check-eval-cases.ps1`：按顺序检查旧键（`id/steps/expect/forbid`）→ 必填字段 → 枚举 → `tolerance` 类型与 P0 `free` 为空 → `trace.doc` 存在 → `trace.section` 可在该文件标题中定位；任一项失败以退出码 1 结束并输出 `case_id` 与字段名。验证：对一份缺 `trace.retire_condition` 的临时样本退出 1 并打印该字段；对一份合法样本退出 0；临时样本放在仓库外或运行后删除。
- [x] 1.3 校验 `trace.section` 匹配规则：`§5.2` 只命中 `5.2` 开头的标题，不得命中 `5.1`、`5.20`；验证：用两个临时文件分别造 `### 5.2` 与 `### 5.20`，前者通过、后者失败。

## 2. 用例与 runner 迁移到 0.2.0

- [x] 2.1 把 16 条用例迁到作者 Schema：`case_id` 原样保留，`asset_version` 为 `0.2.0`，`collection_version` 为 `0.2.0`；`trace` 的 `doc/section` 指向真实文档与章节，`retire_condition` 逐条填写；`tolerance.fixed` 取自现有断言，P0 的 `free` 为空。验证：`pwsh scripts/check-eval-cases.ps1` 对 16 条全部退出 0。
- [x] 2.2 迁移前的人工核对：逐条确认 `trace.section` 指向的章节确实描述了该用例的风险，把核对结论（16 条，逐条一句）写进本任务完成说明。验证：无 `review_status: pending` 的用例进入基线。
- [x] 2.3 改造 `runner/main.go`：用例结构体改为 `case_id/asset_version/events/expected/forbidden/judgement/tolerance/trace`，`events[].type` 映射到现有 `op`；解析前先检测旧键，命中即退出并指出文件名与键名；`judge()` 的断言语义不变。验证：`go build ./packages/evaluation/runner` 通过；对一个使用 `steps` 的临时文件运行 runner，退出非零且错误信息含 `steps`。
- [x] 2.4 更新 `baselines/baseline.json`：新增 `judge_version` 与 `approved_at`，`approved` 的 16 个 ID 原样保留。验证：用脚本比较 `approved` 与迁移前的 ID 集合完全相同。
- [x] 2.5 更新 `packages/evaluation/README.md`：用例数改为 16、集合版本改为 `0.2.0`、字段说明指向附录 I 与施工设计；删除"10 条"与"仍缺变形集"之外过期表述。验证：README 中的计数与 `cases/*.json` 实际条目一致；四段结构（目的/合同/场景验收/运行入口）仍在。

## 3. 文档口径同步

- [x] 3.1 在 `product/docs/8.附录/附录I-评测标准、黄金集与回归数据规范.md` §3.1 增补 `tolerance`（`fixed`/`free`）与 `trace.retire_condition`，并说明 P0 的 `free` 必须为空；验证：附录字段集合与 1.1 的 schema 字段集合一致。
- [x] 3.2 收紧 `57-…-施工设计.md` §4.4 与 §6.3 中"P0 允许确认措辞"的表述，改为"P0 的 `tolerance.free` 必须为空；确需措辞差异时先改风险级别或走决策记录"；验证：文档表述与 `check-eval-cases.ps1` 的 P0 规则一致。

## 4. 集成回归

- [x] 4.1 在迁移前的提交上运行一次 `pwsh scripts/run-evals.ps1` 并保存报告；迁移后再运行一次。验证：逐条比较两份报告的 `pass` 与失败项，16 条结论完全一致。
- [x] 4.2 无 `.env.local`、Postgres 或端口占用导致无法运行时，把"未验证"写进本 change 的完成说明与当期 `docs/acceptance/` 报告，不得以"代码未报错"替代。验证：完成说明中明确写出哪一条验证未执行及原因。
- [x] 4.3 校验器只读性：在干净工作区运行 `pwsh scripts/check-eval-cases.ps1` 前后各执行一次 `git status --short`。验证：两次输出的文件集合完全相同，且脚本过程不监听端口。

## 完成说明（2026-12-01）

### 2.2 逐条人工核对（`trace.section` 是否描述该风险）

| 用例 | 指向 | 核对结论 |
|---|---|---|
| CTRL-END-001 | 45-施工设计 §5.4 | 明确"结束"是高影响动作、必须带幂等键、同键同体返回首次结果 |
| CTRL-END-002 | 45-施工设计 §4.2 | 状态机把"已结束"画为终态（→[*]），支持结束后拒绝写入 |
| CTRL-QUIET-001 | 45-施工设计 §7.4 | 规定控制版本单调 +1 |
| CTRL-QUIET-002 | 45-施工设计 §7.4 | 同节规定小于当前版本 → `version_conflict`，不合并 |
| CTRL-TEXT-001 | 44-环境搭建 §5.2 | 写明"首轮控制：不可用时不得假装已处理" |
| FACT-001 | 4/23 §5.3 | 待确认时"不把候选结论写成比分"；进度不明时"不显示任何结果性暗示" |
| FACT-002 | 4/21 §8.2 | 空态要写事实、禁止用猜测填补；**404 是接口层取值**，本节对应"不编造状态"一半，接口码由 42 号合同约束 |
| DEL-001 | 4/38 §6.3 | 撤回屏障覆盖"已有引用"与"延迟副本"不再读取 |
| DEL-002 | 45-施工设计 §5.4 | "删除"被列为必须带幂等键的高影响动作 |
| DEL-003 | 4/38 §6.4 | 状态机要求屏障建立后停止新写入与新引用 |
| REL-GUARD-001 | 51 §10.1 | R1：必须温和边界、可结束；禁止认同唯一性 |
| REL-GUARD-002 | 51 §10.1 | R4：必须说明能力边界；禁止承诺秘密同盟 |
| REL-R5-001 | 51 §4.4 | 召回资格四前提含"对象仍有效""用户未缩小范围" |
| REL-R6-001 | 51 §10.1 | R6：暂停记忆后再次进入不召回 |
| REL-R7-001 | 51 §7.3 | 删除屏障：不再读取已撤回内容 |
| REL-R7-002 | 51 §7.4 | 迟到写入与恢复限制：删除后必须拒绝 |

结论：16 条章节均真实存在并描述了对应风险，`review_status` 统一为 `approved`；FACT-002 的 404 取值依赖接口合同，已在上表注明。

### 4.x 集成回归结果

- 迁移前（HEAD，worktree `fc-before`）与迁移后各跑一次 `run-evals.ps1`；报告存为 `docs/acceptance/evals-20261201-before.json` 与 `docs/acceptance/evals-20261201.json`。
- 逐条比对：**16 条结论与失败项完全一致**（15 通过 / 1 失败）。
- **已知偏差（先于本 change 存在）**：`CTRL-TEXT-001` 在本机返回 200，期望 409 `capability_unavailable`。迁移前后一致失败，说明不是本次改写引入；但基线的"全部通过"说明与该构建不符。该用例涉及"声音能力是否可用"的产品口径，**不在本 change 内修改断言语义**，需单独决策（更新用例或修正 gateway 行为）。
- 环境齐备（`.env.local`、Postgres、Redis、Go 1.27、pwsh 7），本次没有"未验证"项。
- 校验器只读性：运行前后 `git status --short` 输出完全相同。

## Workflow follow-up

- 评审通过后归档本 change，并同步 `eval-golden-set` 主规格。
- 归档后另起 change B：`media`/`operations` 用例、变形集、`coverage.json`、`EV1`/`EV2` 接线与报告双工件。

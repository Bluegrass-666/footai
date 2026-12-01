# Design

## Context

仓库现状（探查于 2026-12-01，见 57 号施工设计 §2.2）：

- `packages/evaluation/cases/*.json` 共 16 条用例，文件级 `collection_version: 0.1.0`，字段为 `id/steps/expect/forbid`；
- `packages/evaluation/runner/main.go` 单文件 Go runner，15 个 `op`，只走 HTTP；`judge()` 逐字段比较；
- `packages/evaluation/baselines/baseline.json` 批准 16 条 ID；
- `scripts/run-evals.ps1` 起 facts/gateway/privacy/companion 四个进程，跑完即停；不属于本 change 的改动范围；
- 附录 I §3.1 描述作者 Schema，但没有 `tolerance` 与 `trace.retire_condition`；57 号 §3.3 要求容差写在用例里；
- `acceptance.ps1` 的 `EV1`/`EV2` 尚未存在，本 change 不接线。

约束：不改任何服务实现；不改用例 ID、风险级别与断言语义；不保留新旧双读。

## Goals / Non-Goals

**Goals:**

- 一种作者写法：`case_id / asset_version / events / expected / forbidden / judgement / tolerance / trace`；
- 来源可被脚本检查：`trace.doc` 文件存在、`trace.section` 能定位、`risk_id` 与退役条件非空；
- 迁移前后同一条用例的通过/失败结论逐条一致；
- 校验器只读、离线、可单独运行。

**Non-Goals:**

- 不接线 `EV1`/`EV2`，不改 `acceptance.ps1`；
- 不新增 media/operations 用例，不做变形集与覆盖记录；
- 不引入 JSON Schema 运行时或第三方校验库；
- 不改 `run-evals.ps1` 的进程编排与退出码语义。

## Decisions

### D1 单一作者 Schema，执行视图由 runner 映射

用例文件只写作者字段；`events[].type` 是合同，runner 内部映射为 HTTP `op`（见 57 号施工设计 §5.3）。不保留 `steps/expect/forbid` 双读。

- **未选：适配器长期共存。** 会让"哪份是真源"重新变成问题，且与 `CONTEXT.md` 的「用例」词条继续分裂。
- **未选：只改文档对齐代码。** `CONTEXT.md` 与附录 I 描述的是作者视图，反向修订需要改两份产品文档且留下 `steps` 这种实现词。

### D2 `trace.doc` 用仓库相对路径，章节按标题文本匹配

`trace.doc` 写 `product/docs/...` 相对路径（UTF-8，允许中文与空格）；校验时相对仓库根解析。`trace.section` 去掉 `§` 后，在该文件的 Markdown 标题行里查找以该编号开头的标题（如 `## 5.`、`### 5.2`），附录类章节匹配 `附录 A` 形式。

- **未选：路径别名或文档编号。** 编号存在二义（`45 号` 同时指向两份文档），正是本 change 要消除的问题。
- **未选：只校验文件存在、不校验章节。** 差距 E 的实证就是"文件在、章节指错"。

脚本只证明"标题存在"，不证明"内容讲的是这条风险"；后者由 E2 的人工确认承担，并在任务里留一次全量核对记录。

### D3 P0 的 `tolerance.free` 必须为空数组

57 号施工设计 §4.4 允许"只含确认措辞"，但脚本无法判断一句措辞是否承载伤害，因此本 change 取可机器检查的严格读法：P0 一律 `free: []`。确需措辞差异时，先改风险级别或走决策记录，不放宽断言。

- 施工设计 §6.3 的"确认提示措辞 free"表述在本 change 的 T1 中同步收紧，避免文档与脚本两套口径。
- **未选：引入 `tolerance.note` 由人工放行。** 不可检查的字段等于给 P0 留后门。

### D4 校验器用 PowerShell 读 JSON，schema 文件作为文档与未来输入

`scripts/check-eval-cases.ps1` 自带最小结构检查（字段存在、类型、枚举、P0 容差、trace 解析、旧键检测），不引入 JSON Schema 运行时。`schemas/eval-case.schema.json` 与脚本同源维护，供人阅读与后续工具使用。

- **未选：`go test` 里写校验。** 校验对象是 JSON 资产而不是 Go 行为，且 EV1 尚未存在；用 PowerShell 与仓库其他检查脚本同构。
- **未选：引入 `Pester` 或 JSON Schema 库。** 新增依赖，且会改变所有成员的本地环境。

### D5 旧格式检测放在解析之前

runner 与校验器都先用原始 JSON 检查是否出现 `id/steps/expect/forbid` 键，命中即报错并指出文件名与键名，而不是反序列化后报"缺少 events"。这样错误信息能直接指向迁移动作。

- 原因：Go 的 `json.Unmarshal` 会忽略未知键，旧文件会变成"空事件序列"，静默通过或产出误导性失败。

### D6 基线只加元数据，不动批准列表

`baseline.json` 增加 `judge_version` 与 `approved_at`；`approved` 的 16 个 ID 原样保留。基线版本与集合版本解耦：集合升 `0.2.0` 不自动重批基线。

- **未选：随集合版本重建基线。** 那会把"格式迁移"和"保护范围变化"混在一起，掩盖真实差异。

## Risks / Trade-offs

- [迁移改写 16 个文件时误改断言语义] → 迁移前后各跑一次 `run-evals.ps1` 并逐条比对；无环境时在报告中写"未验证"，不声称一致。
- [章节匹配过宽，`§5` 命中 `§5.1`] → 匹配时要求编号后面是行尾、空白或标点，且优先精确匹配；脚本输出命中的标题行供人工核对。
- [P0 严格容差让未来某条用例写不出来] → 该用例先降级为 P1 并记录理由，或走决策记录；不允许在校验器里开口子。
- [中文路径与空格导致 PowerShell 解析失败] → 统一用 `Join-Path` 与 `-LiteralPath`，不拼接字符串。
- [旧的 `run-evals.ps1` 仍被 D7/CP4b/CP4c 调用] → 迁移后这些阶段复跑必须仍通过；本 change 的验证包含一次这些阶段的调用路径（若环境允许）。

## Migration Plan

1. 写 `schemas/eval-case.schema.json`（文档 + 字段清单）；
2. 迁移 16 条用例与 runner（一次性切换，不保留双读）；
3. 写 `scripts/check-eval-cases.ps1`（严格模式，旧键检测在前）；
4. 附录 I §3.1 增补 `tolerance` 与 `trace.retire_condition`；同步施工设计 §6.3 的 P0 容差口径；
5. 有环境时跑迁移前后对比；无环境时记录"未验证"。

**回退**：一次提交整体回退（用例、runner、schema、脚本、附录 I 同属一个意图）；不涉及数据迁移，无不可逆步骤。回退后集合版本回到 `0.1.0`，基线不变。

## Open Questions

无。任务卡 T1–T3 已能覆盖本设计的全部决策。

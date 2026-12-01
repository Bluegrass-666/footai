# Proposal

## Why

57 号施工设计把黄金集定义为"每条用例都能回溯到一条产品风险"的版本化资产。但仓库现状是三套写法并存：57 号 §3.2 用 `case_id/events/expected/forbidden/judges`，附录 I §3.1 用 `case_id/asset_version/judgement/trace`，而真正运行的 runner 用 `id/steps/expect/forbid`。`source` 是自由字符串，已经出现指不到实处的条目（`45 号` 同时指向两份文档，引用的短语在 `product/docs` 下搜不到）；16 条用例都没有 `tolerance` 字段，而 57 号 §3.3 明确要求容差写在用例里。

继续补 `media`/`operations` 用例之前，必须先让格式唯一、来源可校验。否则每新增一条用例，都只是在扩大一份无法自证的资产。

## What Changes

- 新增作者 Schema `packages/evaluation/schemas/eval-case.schema.json`：字段为 `case_id / title / asset_version / domain / risk_level / source_type / capabilities / preconditions / events / expected / forbidden / judgement / tolerance / trace`。
- 新增 `scripts/check-eval-cases.ps1`：校验用例结构完整、`trace` 可解析（`doc` 文件存在、`section` 标题可在文件中定位、`retire_condition` 非空）、`tolerance` 形状合法。
- **BREAKING**：16 条用例与 runner 迁到作者 Schema，集合版本 `0.1.0 → 0.2.0`；旧字段 `id/steps/expect/forbid` 不再被接受，不保留双读；读到旧格式时以明确错误退出。
- `trace` 结构化：`doc / section / risk_id / review_status / retire_condition` 五项必填；`doc` 使用仓库内完整相对路径，消除"45 号"式歧义。
- `tolerance` 入用例：`fixed` 与 `free` 两个字段集合必填；`risk_level: P0` 的 `free` MUST 为空，或只包含无法承载伤害的确认措辞。
- 附录 I §3.1 增补 `tolerance` 与 `trace.retire_condition`，使作者视图与校验脚本同源。
- 用例 ID、风险级别与断言语义 MUST NOT 改变——迁移前后同一条用例的通过/失败结论必须逐条一致。

## Capabilities

### New Capabilities

- `eval-golden-set`: 黄金集用例的唯一作者格式、版本规则、来源追溯与静态校验；覆盖必填字段、容差表达、`trace` 可解析，以及旧格式的明确拒绝。

### Modified Capabilities

无。本 change 不改变任何阶段门禁的通过/失败语义，`EV1`/`EV2` 接线属后续 change。

## Impact

- `packages/evaluation/`：新增 `schemas/`；重写 16 条用例文件；`runner/main.go` 的用例结构体与事件映射；`baselines/baseline.json` 增加 `judge_version` 与 `approved_at`；README 的计数与格式说明。
- `scripts/`：新增 `check-eval-cases.ps1`（只读，不启动服务、不联网）。
- `product/docs/8.附录/附录I-评测标准、黄金集与回归数据规范.md`：§3.1 增补两个字段。
- 不新增依赖、不联网、不改任何服务实现、不改 `FEATURE_*` 默认值、不新增用户资料类别。
- 风险：迁移是机械改动，但断言语义必须逐条核对；任何一条用例在迁移前后结论不同，都按回归处理而不是修基线。

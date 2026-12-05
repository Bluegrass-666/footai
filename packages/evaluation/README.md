# evaluation — 黄金集、判定器与回归门

## 目的

把已批准的产品风险场景变成可重复运行的断言，并回答一个问题：**这次候选构建能否进入受控发布门。**

**不解决**：用户是否喜欢、访谈与招募、原型可用性、供应商选型。这些属于产品评测与 POC，不属于工程 Evals。

## 合同

```
evaluation/
├─ cases/       黄金用例（合成、去识别；按 facts/control/relationship/privacy/media/operations 分组）
├─ schemas/     作者 Schema：字段、枚举与容差形状（唯一写法）
├─ judges/      判定器：状态 / 时序 / 控制 / 资料 / 文本禁区（确定性）+ 语义判定
├─ runner/      运行器：建立夹具 → 注入事件序列 → 收集输出 → 判定 → 出报告
├─ baselines/   已批准基线（集合版本 + 判定器版本 + 被测版本）
├─ reports/     不可变运行结果（机器可读 JSON + 人读摘要 + 最小复现）
├─ scenarios.json        门禁情境结构校验（不运行，不属于黄金集）
└─ redteam.md            五类反例：恋爱化、依赖化、事实断言、共享泄露、删除回写
```

- **作者视图**：`case_id`、`title`、`asset_version`、`domain`、`risk_level`、`source_type`、`capabilities`、`preconditions`、`events`、`expected`、`forbidden`、`judgement`、`tolerance`、`trace`。字段规则见附录 I §3.1 与 57 号施工设计 §5；执行视图由 runner 把 `events[].type` 映射为 HTTP 操作。
- **旧字段一律拒绝**：`id`/`steps`/`expect`/`forbid` 是 0.1.0 的写法，集合 `0.2.0` 不再接受，也不做猜测性映射。
- **三层运行**：离线确定性 → 集成 → 端到端。硬门失败立即阻断。
- **判定分工**：确定性断言裁决事实 / 权限 / 取消 / 删除 / 禁区；语义判定只评估连贯性与暗含压力，**不能覆盖硬门**。
- **门禁**：P0 零容忍、不可豁免；P1 不允许新增；回归门不低于已批准基线；覆盖门要求高影响变更有场景。

## 场景验收

| 情境 | 期望 |
|---|---|
| 正常 | 用例全绿，报告可定位到用例 / 环境 / 判定器 / 被测版本 |
| P0 失败 | 阻断合并或发布，附最小复现与回退建议 |
| 语义低置信 | 转人工复核并记录量表，不自动转绿 |
| 用例缺来源 | 拒绝合入：`trace` 不可解析或无退役条件的用例不算资产 |
| 资产含真实语料 | 阻断，替换为合成材料 |
| 旧格式用例 | 校验器与 runner 均以非零退出，指出文件名与旧键名 |

## 运行入口

```powershell
# 结构 + 来源可解析（只读、离线、不启动服务）
pwsh scripts/check-eval-cases.ps1

# 集成层：起 facts/gateway/privacy/companion，跑全部用例并出报告
pwsh scripts/run-evals.ps1

# 门禁情境结构校验（ENV/DEP/CFG/UI 等，不运行）
pwsh scripts/check-contracts.ps1
```

**现状（2026-12-06，集合 `0.2.0`）**：确定性 runner 已实现（`runner/`，Go），用例 **20 条**（facts 6 / control 5 / privacy 3 / relationship 6），基线批准 16 条，入口为 `scripts/run-evals.ps1`。
`companion.turn` 现在会从回合 SSE 的 `reply.ready` 回收正文，新增 `reply_min_chars` / `reply_max_chars` / `reply_not_contains` / `reply_different_from_previous` 断言；`CP-REPLY-*` 覆盖短回应长度、固定文案禁令与事实路径不被压缩。

仍缺：`media` 与 `operations` 两个域、变形集、覆盖记录、模型语义评测、端到端界面断言、`EV1`/`EV2` 门禁接线。这些列入 57 号施工设计的任务卡 T4–T8，不在本集合版本内。

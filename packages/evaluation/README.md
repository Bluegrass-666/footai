# evaluation — 黄金集、判定器与回归门

## 目的

把已批准的产品风险场景变成可重复运行的断言，并回答一个问题：**这次候选构建能否进入受控发布门。**

**不解决**：用户是否喜欢、访谈与招募、原型可用性、供应商选型。这些属于产品评测与 POC，不属于工程 Evals。

## 合同

```
evaluation/
├─ cases/       黄金用例（合成、去识别；按 facts/control/relationship/privacy/media/operations 分组）
├─ judges/      判定器：状态 / 时序 / 控制 / 资料 / 文本禁区（确定性）+ 语义判定
├─ runner/      运行器：建立夹具 → 注入事件序列 → 收集输出 → 判定 → 出报告
├─ baselines/   已批准基线（集合版本 + 被测版本 + 判定器版本）
├─ reports/     不可变运行结果（机器可读 JSON + 人读摘要 + 最小复现）
├─ scenarios.json        S0–S2 阶段的情境（id/title/given/when/then/must_not/severity）
└─ redteam.md            五类反例：恋爱化、依赖化、事实断言、共享泄露、删除回写
```

- **用例最小字段**：`case_id`、`collection_version`、`risk_level`、`capabilities`、`preconditions`、`events`、`expected`、`forbidden`、`judges`。
- **三层运行**：离线确定性 → 集成 → 端到端。硬门失败立即阻断。
- **判定分工**：确定性断言裁决事实 / 权限 / 取消 / 删除 / 禁区；语义判定只评估连贯性与暗含压力，**不能覆盖硬门**。
- **门禁**：P0 零容忍、不可豁免；P1 不允许新增；回归门不低于已批准基线；覆盖门要求高影响变更有场景。

## 场景验收

| 情境 | 期望 |
|---|---|
| 正常 | 用例全绿，报告可定位到用例 / 环境 / 判定器 / 被测版本 |
| P0 失败 | 阻断合并或发布，附最小复现与回退建议 |
| 语义低置信 | 转人工复核并记录量表，不自动转绿 |
| 用例缺来源 | 拒绝合入：无风险编号或无退役条件的用例不算资产 |
| 资产含真实语料 | 阻断，替换为合成材料 |
| 豁免 | 有负责人、到期日与缩小范围，否则不成立 |

## 运行入口

```powershell
# S2 后可用；本阶段只校验情境结构完整，不调用模型
pwsh scripts/check-contracts.ps1
```

首批只要求：情境文件结构完整、P0/P1 级别齐全、反例五类在位。模型评测在 S3 之后接入。

**S5 现状**：确定性 runner 已实现（`runner/`，Go），用例 10 条（`cases/*.json`），
基线在 `baselines/baseline.json`，入口为 `scripts/run-evals.ps1`。
仍缺：模型语义评测、端到端界面断言、变形集、CI 接入。

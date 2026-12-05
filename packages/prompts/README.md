# prompts — 可审议提示词与规则卡

## 目的

把角色行为约束、事实使用规则和施工指令做成**版本化工件**，而不是聊天记录里的临时约定。

**不解决**：模型实现、评分（属 `../evaluation`）、产品决策（属 `../../../research/decisions`）。

## 合同

```
prompts/
├─ README.md
├─ 01-local-quiet-control.md        本场安静控制
├─ 02-pending-fact-state.md         待确认事实的用户可见状态
├─ 03-deletion-no-writeback.md      删除与防回写
├─ 04-relationship-boundary.md      关系边界与修复
├─ 05-safety-turn-adjudicator.md    安全回合裁决（58 号 §9.1）
├─ 06-operator-config-review.md     运营配置审查（58 号 §9.2）
├─ 07-incident-response-summary.md  事件响应摘要（58 号 §9.3）
├─ companion-short-reply/           待确认/情绪/陪聊短回应（v1/v2/v3）
├─ companion-mood-label/            情绪语义标签（v1）
├─ replay-commentary/               回放事件解说
├─ replay-opening/                  回放开场白
└─ review-checklist.md              发出前审阅清单
```

（文件名与 `44-环境搭建与项目骨架.md` §9 的三份模板一一对应；文件内容在 S2 落地。）

**05–07 是审议材料，未接入运行时**：陪伴回合仍使用 `services/companion/internal/llm` 的 SystemPrompt；把它们接进运行时需要新的决策记录。

- **每份必须含六段**：任务目标 / 允许范围 / 禁止范围 / 输入证据 / 验收条件 / 停止条件。
- **版本**：每次修改升版本号并写明变更理由，旧版本保留可追溯。
- **禁止**：出现真实用户语料、真实密钥、可识别研究参与者原话。

## 场景验收

| 情境 | 期望 |
|---|---|
| 提示词缺停止条件 | 任务不派发，记录为流程缺陷 |
| 提示词要求扩大数据类别 | 拒绝执行并回到产品决策 |
| 模型提议"顺手"改动边界 | 停下并输出缺口，不自行实施 |
| 审阅 | 清单逐项通过，模糊词（更自然 / 更聪明 / 更有陪伴感）必须先定义 |

## 运行入口

本目录无运行代码。评审方式：人工审阅 + 清单核对；结构校验由 `scripts/check-contracts.ps1` 覆盖。

# Design

## Context

- 输入与规划：`services/companion/internal/gate`（控制优先、事实白名单、关系与文本禁区、句长）与 `plan`（表达许可、关系词与禁止模式）。
- 输出：`gate.Evaluate` 在生成之后、返回之前再次校验；`repair` 规定越界后的六步修复顺序。
- 呈现：director 的 stage / delivery / playback 与 tts 的取消路径；guardrail/redteam 场景提供端到端证据。
- 复核：`scripts/guardrail-scenario.ps1`（gr1–gr12）、`scripts/redteam-scenario.ps1`（R1–R18）与反馈入口。
- `packages/prompts` 现有四张规则卡与审阅清单，没有 58 号 §9 的三条提示词。

## Goals / Non-Goals

**Goals:**

- 一张表能回答：五个位置各自在哪、查什么、哪一格空着。
- 缺失的三条提示词以审议材料补齐，与 58 号 §9 同源。
- 缺口有编号与去向，不悄悄消失。

**Non-Goals:**

- 不接语义模型判定、不改护栏阈值、不改服务代码。
- 不把 `packages/prompts` 的提示词直接作为运行时 SystemPrompt；companion 仍用 `llm.SystemPrompt`。
- 不修对照中发现的缺口（它们去 W7 或单独一单）。

## Decisions

### 1. 对照表写进 58 号附录 D

改 58 号施工设计本身，不另建治理文档：W4 卡允许改动范围就是"本设计 + `packages/prompts`"，附录能让设计与证据同处一份文件。每个位置一行：

| 位置 | 代码入口 | 已有检查 | 缺口 |
|---|---|---|---|
| 输入接收 | gate / plan | 控制先执行、关系词、文本禁区 | 攻击/欺诈分类的覆盖说明 |
| 回合规划 | plan.Build | 表达许可、禁止模式、句长预算 | 无 |
| 生成输出 | gate.Evaluate | 事实白名单、关系门、文本门、长度门 | 无 |
| 呈现执行 | director stage/delivery/playback、tts 取消 | 可见性、取消、共享环境静音 | 媒体级断言归 59 |
| 复核与学习 | guardrail / redteam / feedback | gr1–gr12、R1–R18 | 误伤反馈去向未登记 |

（实现时按真实函数与行号填实，本表为形状示例。）

### 2. 三条提示词作为审议材料

新增 `05-safety-turn-adjudicator.md`、`06-operator-config-review.md`、`07-incident-response-summary.md`，正文取自 58 号 §9.1–§9.3，补版本与用途头。README 增加索引，并写明"未接入运行时；改动需新的决策记录"。

### 3. 缺口只登记

每个缺口写：编号、位置、用户后果、当前缓解、去向（W7 演练或新单）。本变更不创建代码任务卡。

### 4. 纯文档，跳过规格增量

运行时行为、契约与门禁语义均未改变，`.openspec.yaml` 设 `skip_specs: true`；归档只移动变更目录，不产生主规格改动。

## Risks / Trade-offs

- **对照表随代码漂移** → 表里写死文件与函数名，W7 接线演练时复核一次。
- **提示词被误当作运行时提示** → README 与文件头明确"审议材料，未接线"。
- **缺口列表变成无人负责的待办** → 每条缺口必须写去向；没有去向的不入库，直接在附录标"不适用"。

## Migration Plan

无。回退是删除附录 D、三个提示词与交接记录。

## Open Questions

无。

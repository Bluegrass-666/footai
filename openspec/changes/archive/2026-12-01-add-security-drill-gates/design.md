# Design

## Context

- `acceptance.ps1` 用 `$checks` 列表驱动，`Kind` 支持 `script`（退出码 3 记未验证）与 `gotest`（`--- SKIP` 记未验证）；`ValidateSet` 是唯一阶段名单。
- 已有可复用的场景：`scenario-ops-unauthorized`、`scenario-observation-isolation`、`scenario-session-binding`、`scenario-rt3`、`drill-fact-reverse`、`drill-safety-reverse`（未接线）。
- `check-log-fields.ps1` 已存在但只手动跑。
- 58 号附录的 DR 映射：DR-01/05 → RT3，DR-02 → OC2/OC5，DR-03 → I 阶段，DR-06 → D3/D6/D7，DR-07 → I5，DR-11 → RT2/RT4，DR-12 → D6；DR-04/08/10 无直接证据；DR-09 无观测管道。

## Goals / Non-Goals

**Goals:**

- SEC1/SEC2/DR1 能单独跑，报告可追溯，未验证不冒充通过。
- 十二个 DR 在一张表里各自有状态与证据位置。
- 人工演练与可执行演练分列。

**Non-Goals:**

- 不重跑 D7 已覆盖的场景，不把 DR1 变成第二个 D7。
- 不改服务、契约、指标或 `FEATURE_*`。
- 不为缺口新建复杂注入工具；DR-04/08/10 先以人工记录落地。

## Decisions

### 1. 三个阶段码的组成

| 阶段 | 检查 |
|---|---|
| SEC1 | `go test` gateway store、facts operator、gateway handler；`scenario-ops-unauthorized`、`scenario-observation-isolation`、`scenario-session-binding` |
| SEC2 | `go test` `gokit/logging`、`gokit/httpx`；`check-log-fields.ps1` |
| DR1 | `drill-safety-reverse.ps1`；内置登记完整性检查 |

SEC1 里的 store 单测需要 `POSTGRES_DSN`，缺 DSN 时按 SKIP 记"未验证"，整体不放行。

### 2. DR1 只跑演练专用脚本

已由其它阶段覆盖的 DR 在登记表标"覆盖来源"，DR1 不重复执行。这样 DR1 保持分钟级，又不会因为"别处跑过"而失去独立门禁的意义。

### 3. 登记文件是结构化表 + 四份记录

`operations/drills/README.md` 放模板与 DR-01…12 表（字段：编号、来源、证据、状态、负责人角色）。状态为"人工演练"的必须有 `DR-xx.md`；"不适用"必须写理由。DR1 的内置检查验证：README 存在、十二行齐全、人工记录文件存在。

### 4. 人工记录字段

沿用附录 A：不变量、范围与负责人角色、注入方式、开始/停止条件、自动收缩、用户可见影响、观察字段、回退、结果（通过/未通过/未验证）、去向。

### 5. 不嵌套 D7

D7 不调用 SEC1/SEC2/DR1，三者各自独立；D7 保留原有场景调用。发布时若要"全绿"，由 59 号组装，而不是在 D7 里隐式扩大。

## Risks / Trade-offs

- **SEC1 变慢**：三个场景 + 三个包单测约数分钟；接受，安全门独立跑。
- **固定端口冲突**：场景顺序执行；SEC1 内不并行。
- **登记表漂移**：DR1 内置检查只验证结构，不验证语义；状态与证据由评审确认。
- **人工记录被当成通过**：报告与交接明确"人工演练不计入门禁通过"。

## Migration Plan

无迁移。新增阶段码与文件；回退是删除三个阶段码、登记目录与检查块。

## Open Questions

无。

# Tasks

## 1. 演练登记

- [x] 1.1 新建 `operations/drills/README.md`：登记模板与 DR-01…DR-12 表，每行写来源场景、证据位置、状态（可执行门禁 / 其它阶段覆盖 / 人工演练 / 不适用）与负责人角色。验证：十二行齐全；没有状态或证据为空的行。
- [x] 1.2 新建 `operations/drills/DR-04.md`、`DR-08.md`、`DR-10.md`（人工演练记录）与 `DR-09.md`（不适用理由）。验证：每份都含不变量、停止条件、用户可见影响、回退与结论；DR-09 写明"无观测管道"。

## 2. SEC1 身份与授权

- [x] 2.1 `acceptance.ps1` 的 `ValidateSet` 增加 `SEC1`；加入 gotest（gateway store、facts operator、gateway handler）与三个场景脚本（ops-unauthorized、observation-isolation、session-binding）。验证：`pwsh scripts/acceptance.ps1 -Stage SEC1` 生成报告；缺 DSN 时数据库项为"未验证"且整体不放行。

## 3. SEC2 日志与信号

- [x] 3.1 `ValidateSet` 增加 `SEC2`；加入 `gokit/logging`、`gokit/httpx` 单测与 `check-log-fields.ps1`。验证：`-Stage SEC2` 在没有数据库的机器上可跑完，报告为通过或未验证（不是假绿）。

## 4. DR1 故障演练

- [x] 4.1 `ValidateSet` 增加 `DR1`；加入 `drill-safety-reverse.ps1`，并新增内置登记检查：`operations/drills/README.md` 存在、DR-01…12 齐全、人工记录文件存在。验证：`-Stage DR1` 通过；删掉一行登记后检查失败（可用临时副本验证）。

## 5. 集成与交接

- [x] 5.1 复跑 `acceptance.ps1 -Stage D6` 与 `-Stage D7`，确认新增阶段码与检查块不影响既有阶段。验证：D6 6/6、D7 15/15。
- [x] 5.2 在 `docs/handover/W7.md` 记录：三阶段组成、DR 覆盖来源、人工演练不计入通过、回退方法。验证：交接记录含上述四项。

## Workflow follow-up

- 按项目评审要求完成审阅后，`openspec archive add-security-drill-gates` 同步主规格。
- 归档后确认 `openspec/specs/security-drill-gates` 已包含全部要求。

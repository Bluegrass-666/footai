# release — 发布证据包与发布决定

## 目的

保存每一次发布决定的依据：某个候选开放了什么、凭什么开放、哪些没有证据、谁签的字、什么时候失效。

它是 59 号施工设计 §7 的落点，回答"这次发布凭什么"，**不解决**：一次命令跑出了什么（那是 `docs/acceptance/`）、灰度怎么放大（那是 60 号）、安全门禁怎么断言（那是 58 号）。

**`RG1` 通过不等于可以发布。** `RG1` 只断言证据包结构完整；发布是人的决定，见本目录每个候选的 `decision.md`。

## 合同

- **目录**：`docs/release/<YYYY.MM.N>/`，一个候选一个目录；`_template/` 是模板，不参与 `RG1` 判定。
- **必备文件**：`scope.md`、`versions.md`、`gates.md`、`diff.md`、`unknowns.md`、`rollback.md`、`decision.md`、`manifest.json`。缺一即 `RG1` 失败。
- **候选命名**：`YYYY.MM.N`，月内递增；**不是代码版本号**，与 commit 无绑定。范围缩小不开新候选；范围扩大必须新候选。
- **三种决定**：`controlled`（受控开放）/ `limited`（限制开放）/ `paused`（暂停）。`decision.md` 与 `manifest.decision` 必须一致；任一 `PG` 为 `blocked` 时只能是 `limited` 或 `paused`，且 `closed_capabilities` 非空。
- **门的结论**：`pass` / `limited` / `blocked` / `unverified`。`pass` 与 `limited` 必须带证据文件；`unverified` 必须显式写，不得省略。
- **场景状态**：`covered` / `partial` / `missing` / `manual`。**门只认 `covered`**；`partial` 不得作为某门通过的唯一依据。
- **复核日**：`review_date` 必填，不设默认天数。过期的证据包对下一次候选无效。
- **保留**：R4 受限责任；保留至下一次同范围候选通过后 90 天或 12 个月，取较早者；不参与备份恢复。
- **禁止**：真实用户内容、原始音频、可识别会话信息、真实赛事账号；无法说明用途与保留期的工件不得入包。

## 场景验收

| 情境 | 期望 |
|---|---|
| 全新候选 | 按施工设计 §7 的字段装配；`RG1` 报"缺件"而不是通过 |
| 有门未验证 | `unverified` 显式出现在 `gates.md` 与 `manifest.json`；决定只能是 `limited` 或 `paused` |
| 有门失败 | 关闭清单非空；决定与关闭的能力一致 |
| 证据路径失效 | `RG1` 判失败（引用的文件不存在） |
| 范围声明排除移动端 | 矩阵与证据里不得出现移动端"通过" |
| 复核日已过 | 该包不能支撑新候选；新候选必须重新走 V1–V7 |
| 临时改枚举求绿 | 视为假绿；`RG1` 报告写明"不是发布许可"，仓库不接受 |

## 运行入口

```powershell
# 结构自检（TG6 合入后可用）；-Candidate 指向目录名
pwsh scripts/acceptance.ps1 -Stage RG1 -Candidate 2026.12.1

# 与之配套的阶段门禁
pwsh scripts/acceptance.ps1 -Stage SEC1   # 身份与授权
pwsh scripts/acceptance.ps1 -Stage DR1    # 故障演练登记
```

模板：`_template/` 提供 `scope.md`、`versions.md`、`gates.md`（TG1）、`manifest.json`（TG7）、`release-notes.md`（TG8）、`decision.md`、`diff.md`、`unknowns.md`、`rollback.md`（2026-12-01 补齐）。模板里的占位符故意不合法，通不过 `RG1`；真实候选装配时按字段填写。流程与判定口径见 `product/docs/5.AI Coding工程实践/59-端到端验收与发布门禁-施工设计.md` §6–§8。

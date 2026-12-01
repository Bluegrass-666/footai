# 复核包（一页纸）——候选 2026.12.1

> 给签字人：只读这一页即可作出决定；细节在 `decision.md`、`gates.md`、`unknowns.md`。

## 这是什么

只开放 **L0 文字与快照**（读事实、等待说明、严格保护、静音、结束、删除、文字提问）。
声音、语音、舞台、记忆、主动性、移动端、减少动效全部**排除**。

## 七道门（结论 · 证据）

| 门 | 结论 | 证据（点开可查） |
|---|---|---|
| PG0 基础控制 | **pass** | `docs/acceptance/CP6-web-windows-chrome-20261130.md`、`CP6-web-macos-safari-20261130.md`、`CP6-screen-reader-check.md` |
| PG1 事实可信 | **pass** | `docs/acceptance/D7-20261201.md`、`CP6b-20261129.md` |
| PG2 实时恢复 | limited | `RT1–RT4-20261201.md`（只开轮询，实时主题未开） |
| PG3 语音与音频 | unverified | 本候选不开放语音 |
| PG4 关系与记忆 | limited | `SEC1-20261201.md`、`CP4b-20261129.md` |
| PG5 无障碍与性能 | limited | 四格报告 + 读屏清单 |
| PG6 运行恢复 | **pass** | `SEC1` 9/9、`SEC2` 6/6、`DR1` 5/5（2026-12-01 复跑） |

## 关闭清单

`voice` / `stage` / `memory` / `proactive`（平台维度：`mobile`、`reduced-motion`）。

## 未验证项（决定前必须知道）

| 项 | 现状 | 到期 |
|---|---|---|
| A5 真实场景研究 | 未做 | 2026-03-01 |
| 五个 partial 的人工回填（SC4/5/8/11/12） | 未执行 | 2026-12-15 |
| 四格矩阵时效 | 旧构建结论（11-30） | 2026-12-15 |
| SC10 真机噪声 | 负面信号，语音已关闭 | 待产品决定 |
| 移动端 | 零证据 | — |

## 如何自行复核（三条命令）

```powershell
pwsh scripts/acceptance.ps1 -Stage RG1 -Candidate 2026.12.1 -ProductDocsRoot product/docs
pwsh scripts/acceptance.ps1 -Stage SEC1 -ProductDocsRoot product/docs
pwsh scripts/acceptance.ps1 -Stage DR1 -ProductDocsRoot product/docs
```

## 签字

- 决定：**limited**（已起草，未生效）
- 产品负责人：`______________`  日期：`__________`
- 隐私/安全复核：`______________`  日期：`__________`

> 签字前不具发布效力；`RG1` 通过只说明结构完整。

# 复核包（一页纸）——候选 2026.12.2

> 与 2026.12.1 的差别只有一处：**新增 L1 低频实时（证据就绪，开关未放行）**。

## 这是什么

L0 文字与快照 ＋ L1 低频实时。`FEATURE_REALTIME` 仍为 `false`：**L1 目前对用户不可见**，放行与否是独立的产品决定（红线 8）。

## 七道门（结论 · 证据）

| 门 | 结论 | 证据（点开可查） |
|---|---|---|
| PG0 基础控制 | **pass** | 四格报告、`CP6-screen-reader-check.md` |
| PG1 事实可信 | **pass** | `D7-20261201.md`、`CP6b-20261129.md` |
| PG2 实时恢复 | limited | `RT1–RT4-20261201.md`；SC5 并发缺口未补 |
| PG3 语音与音频 | unverified | 不开放 |
| PG4 关系与记忆 | limited | `SEC1-20261201.md`、`CP4b-20261129.md` |
| PG5 无障碍与性能 | limited | 四格报告、读屏清单 |
| PG6 运行恢复 | **pass** | `SEC1` 9/9、`SEC2` 6/6、`DR1` 5/5 |

## 关闭清单

`voice` / `stage` / `memory` / `proactive`（平台维度：`mobile`、`reduced-motion`）。

## 未验证项（决定前必须知道）

| 项 | 现状 |
|---|---|
| `FEATURE_REALTIME` 放行 | 未放行；L1 不可见 |
| SC5 三路并发（含实时在途） | partial；TG12 未做 |
| SC11 后台恢复 | partial |
| 五个 partial 人工回填 | 未执行 |
| 四格矩阵时效 | 旧构建结论 |
| A5 研究 | 未做 |
| SC10 噪声 / 移动端 | 未验证 / 零证据 |

## 如何自行复核

```powershell
pwsh scripts/acceptance.ps1 -Stage RG1 -Candidate 2026.12.2 -ProductDocsRoot product/docs
pwsh scripts/acceptance.ps1 -Stage RT1 -ProductDocsRoot product/docs   # …RT2/RT3/RT4 同理
```

## 签字

- 决定：**limited**（已起草，未生效）
- 产品负责人：产品负责人　日期：2026-12-01
- 隐私/安全复核：产品负责人　日期：2026-12-01
- L1 是否放行（`FEATURE_REALTIME`）：**是**　签字：产品负责人　2026-12-01

> 已于 2026-12-01 签署；`FEATURE_REALTIME` 放行，仓库默认值不变。

# acceptance — 验收报告

## 目的

保存每个提交点的门禁结果（S0–S2 为历史报告；D1–D7 起由 `scripts/acceptance.ps1` 生成），作为"能力确实成立"的证据，而不是"命令跑过一遍"。

**不解决**：发布审批（属 6.上市与商业落地）、研究结论。

## 合同

- 命名：`<stage>-<YYYYMMDD>.md`，由 `scripts/acceptance.ps1` 生成后人工补充结论。
- 每份报告必须含：被验证的验收项、执行命令、原始输出摘要、失败项、**未验证项**、结论（通过 / 部分通过 / 阻断）。
- 不得含个人路径、口令、真实用户内容。
- 失败不是"再跑一次"，而是收缩范围或停在当前提交点。

## 场景验收

| 情境 | 期望 |
|---|---|
| 全通过 | 打标签 `s0-baseline` / `s1-local-deps` / `s2-contracts` / `d1-language` 起 |
| 部分失败 | 明确阻断项与补齐动作，不打标签 |
| 反向演练 | 记录"拒绝执行"的行为，而非只记录能跑通的部分 |

## 运行入口

```powershell
# D1–D7：每阶段一条命令；D1 需先设置 FOOTBALL_PRODUCT_DOCS 指向产品文档 docs 根目录
pwsh scripts/acceptance.ps1 -Stage D1
```

## 反向演练必做项

1. 不填任何外部密钥 → 服务仍启动，`/version` 显示未配置，客户端给出中性提示；
2. 停掉 postgres → `/readyz` 503、`/healthz` 200；
3. `FEATURE_CROSS_MATCH_MEMORY=true` → `check-defaults.ps1` 失败；
4. 删除范围不明 → 能力保持关闭并记为阻塞；
5. 提示词缺停止条件 → 任务不派发。

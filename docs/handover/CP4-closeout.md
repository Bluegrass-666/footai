# CP4-closeout 交接卡：许可到期与运行指标

> 阶段：51 号收尾（`add-relationship-closeout`）
> 日期：2026-11-28

## 1. 用户结果

- 用户现在能为每一项许可选择"本场 / 30 天 / 长期"，选完界面显示具体到期日；到期后该项自动停止使用，并提示需要重新选择。
- 没选到期时间时，界面仍显示"还没有设置到期，可以随时设定"——系统不会替用户补一个默认期限。
- 角色引用保存过的内容时，来源提示里也带该内容的到期信息。
- 六项运行指标可以用一条命令跑出来，报告在 `docs/acceptance/relationship-metrics-<日期>.md`。

## 2. 改动文件

| 层 | 文件 | 说明 |
|---|---|---|
| 用户端 | `apps/companion_client/lib/profile_page.dart` | 到期三档（本场 / 30 天 / 长期）、`profileExpiryAt` 换算、过期态文案 |
| 用户端 | `apps/companion_client/lib/ask/ask_api.dart`、`ask_panel.dart` | 召回条目带 `expiresAt`，来源提示显示到期或"还没有设置到期" |
| 脚本 | `scripts/relationship-metrics.ps1`（新增） | 六项指标：三项运行数据查库，四项场景证据读阶段报告；缺失写"无数据" |
| 运营 | `operations/data-governance/README.md` | 六项指标口径、两类来源分列、不可替代项 |
| 门禁 | `scripts/acceptance.ps1` | 新增 `CP4-closeout` 阶段（指标脚本 + CP4a/CP4b 场景） |
| 证据 | `docs/acceptance/relationship-metrics-20261128.md`、`docs/acceptance/CP4-closeout-20261128.md` | 首份指标报告与阶段报告 |

## 3. 命令与结果

```powershell
pwsh scripts/relationship-metrics.ps1                          # 退出码 0，报告含六项
pwsh scripts/acceptance.ps1 -Stage CP4-closeout -ProductDocsRoot product/docs   # 通过 6 / 失败 0
回归：CP4a / CP4b / CP4c / CP4d                                # 退出码全为 0
cd apps/companion_client; flutter analyze                      # No issues found
```

首份指标读数（本机开发库）：

| 指标 | 来源 | 数值 |
|---|---|---|
| 删除防回写率 | 运行数据 | 100.0%（屏障 85 条，违规 0 条） |
| 跨会话隔离违规数 | 运行数据 | 0 条 |
| 召回可解释率（运行侧） | 运行数据 | 100.0%（28/28） |
| 用户控制成功率 | 场景证据 | CP4a 100%（5/5） |
| 边界收缩正确率 | 场景证据 | CP4d 100%（5/5） |
| 纠正修复率 | 场景证据 | CP4a / CP4b 各 100%（5/5、5/5） |

## 4. 未解决风险

1. **三项"运行数据"里有两项是开发库读数**：85 条屏障来自历次场景运行，不代表线上规模；指标脚本只保证口径可复跑，不保证样本代表性。
2. **跨会话隔离违规数的口径是本轮新定义的**：用"活跃对象挂在非 verified 或已关闭主体上"来衡量，能覆盖主体边界，但覆盖不到"同一主体跨会话读取"这一层（那需要读取日志，本轮没有）。
3. **四项场景证据读的是阶段报告**，报告不存在时显示"无数据"。这意味着指标的新鲜度取决于最近一次跑门禁的时间。
4. **"长期"固定 365 天**，没有按赛季计算；需要时改 `profileExpiryOptions` 一处即可。
5. **到期只能设不能一键清空**：用户想回到"未设置到期"状态目前没有入口，只能重设成更远的档位。

## 5. 迁移与回退

- 无迁移、无新表、无接口改动：`expires_at` 自 1.9.0 存在，客户端只是补了设置入口。
- **回退方法**：客户端删除到期按钮与相关方法即回到"只能看不能设"；指标脚本与运营文档删除即可，不涉及数据。

## 6. 51 号剩余欠账

已决定不做、留问题卡的两项：

- **共同记录前端入口**（存得进、召得回，用户看不见也删不了）。
- **身份不确定自动检测**（只在共享显示与删除中收缩，这个信号没接）。

均已记录在 `docs/handover/CP4b.md` 与 `docs/handover/CP4d.md` 的相关条目下。

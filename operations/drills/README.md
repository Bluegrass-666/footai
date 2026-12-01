# drills — 故障演练登记

## 目的

让每个故障注入场景都能回答：证据在哪里、是自动跑的还是人跑的、谁负责复演、什么条件下停止。**不解决**：产品决策、事件复盘（属 `../runbooks`）。

## 合同

- 登记表必须覆盖 DR-01…DR-12；每行写来源场景、证据位置、状态、负责人角色。
- 状态只能是：`可执行门禁` / `其它阶段覆盖` / `人工演练` / `不适用`。
- `人工演练` 必须有独立记录文件；`不适用` 必须写理由。
- 可执行与人工**不得混计**：人工演练不计入门禁通过。

## 登记表

| 编号 | 来源 | 证据位置 | 状态 | 负责人角色 |
|---|---|---|---|---|
| DR-01 | 会话令牌过期/重放 | `scenario-rt3.ps1`（RT3） | 其它阶段覆盖 | 实时负责人 |
| DR-02 | 运营角色越权 | `scenario-ops-unauthorized.ps1`（OC2/OC5、SEC1）；`drill-safety-reverse.ps1`（DR1） | 可执行门禁 | 运营负责人 |
| DR-03 | 单一来源错误/延迟 | `scenario-source-lag.ps1`、`scenario-cache-expiry.ps1`（I 阶段） | 其它阶段覆盖 | 事实负责人 |
| DR-04 | 更正抵达时音频正在准备 | `DR-04.md` | 人工演练 | 呈现负责人 |
| DR-05 | 用户结束后迟到回合返回 | `scenario-rt3.ps1`（RT3）+ 黄金集控制用例（EV2） | 其它阶段覆盖 | 实时负责人 |
| DR-06 | 删除后异步转写/偏好写回 | `scenario-deletion.ps1`、`scenario-cross-device-delete.ps1`、DB3 | 其它阶段覆盖 | 隐私负责人 |
| DR-07 | 缓存返回陈旧事实 | `scenario-stale-version.ps1`（I5） | 其它阶段覆盖 | 事实负责人 |
| DR-08 | 语音合成超时/不可用 | `DR-08.md` | 人工演练 | 声音负责人 |
| DR-09 | 指标/日志管道不可用 | `DR-09.md`（无观测管道） | 不适用 | 可观测负责人 |
| DR-10 | 数据库延迟/部分不可用 | `DR-10.md` | 人工演练 | 持久化负责人 |
| DR-11 | 出站队列重复/重连 | `scenario-rt2.ps1`、`scenario-rt4.ps1`（RT2/RT4） | 其它阶段覆盖 | 实时负责人 |
| DR-12 | 共享设备切换 | `scenario-shared-display.ps1`（D6） | 其它阶段覆盖 | 用户端负责人 |

## 记录模板

```yaml
drill_id: DR-xx
source_scenario: <58 号 §7.2 对应场景>
date: YYYY-MM-DD
invariant: <这次演练必须证明什么仍然成立>
scope: <受控场次、合成身份、负责人角色>
injection: <来源/网络/权限/依赖，单一或明确组合>
start_condition: <何时开始>
stop_conditions: [影响真实用户, 无法确认资料隔离, 控制失效]
auto_shrink: <系统先做什么>
user_visible: <用户会看到哪条说明>
observed_fields: [request_id, route, status]
rollback: <复原后不补播旧内容>
result: pass | fail | unverified
followups: [<去向：W7 / 59 / 新单>]
```

## 场景验收

| 情境 | 期望 |
|---|---|
| 登记缺行 | DR1 的内置检查失败并列出缺失编号 |
| 人工记录缺失 | DR1 检查失败，指出编号 |
| 人工演练想记为通过 | 拒绝；报告单列"人工演练" |
| 演练影响真实用户 | 立即停止注入并启动事件响应 |

## 运行入口

```powershell
pwsh scripts/acceptance.ps1 -Stage DR1
```

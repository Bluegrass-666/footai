# CP5 补丁交接卡：严格保护与用户观察接入舞台

> 变更：`add-stage-strict-protection-gating`
> 日期：2026-11-28

## 1. 用户结果

- 把防剧透切到严格保护后，角色立刻安静下来：不再有任何动作，即使进球已确认。
- 用户刚说过自己看到了什么时，角色进入"在听你说"的状态，不插比赛式大动作，也不会把这句话当成事实。

## 2. 改动文件

| 层 | 文件 | 说明 |
|---|---|---|
| 服务 | `services/director/internal/stage/state.go` | `Control` 增 `SpoilerStrict`、`UserObserved`；优先级改为 结束 → 严格保护 → 安静/低动态/隐藏 → 用户观察或输入 → 待确认 → 基线 |
| 服务 | `services/director/internal/stage/store.go` | `sessionRow` 增 `SpoilerMode` 并读 `spoiler_mode` |
| 服务 | `services/director/internal/stage/http.go` | 用既有 `source.LatestObservationAt` 判断 60 秒观察窗口 |
| 服务 | `services/director/internal/stage/state_test.go` | 新增 7 条用例（严格保护压过事实/观察/输入、结束优先、观察进入 user_turn 等） |
| 门禁 | `scripts/stage-scenario.ps1` | 新增 st21、st22；**修正一处条件语法 bug**（见 §4） |

## 3. 命令与结果

```powershell
go test ./services/director/internal/stage/   # 通过
pwsh scripts/stage-scenario.ps1 -Case all     # 通过 42 / 失败 0（st1–st22）
pwsh scripts/acceptance.ps1 -Stage CP5b        # 退出码 0
pwsh scripts/acceptance.ps1 -Stage CP5d        # 退出码 0
pwsh scripts/stage-scenario.ps1 -Case st22     # 通过 2 / 失败 0（单用例已修复）
```

## 4. 施工中发现并修掉的测试脚本 bug

场景脚本里多处写成 `if (Want 'st6' -or Want 'st7' ...)`。PowerShell 在**参数模式**下把 `-or` 当成传给函数的参数，于是只判断了第一个用例：

- `-Case all` 看起来全绿（列表包含第一个用例）；
- 单独选后面任何一个用例（如 `-Case st9`、`-Case st22`）会**静默跳过**，报告"通过 0 / 失败 0"却退出码 0。

已改为 `(Want 'st6') -or (Want 'st7')` 的显式写法。这是本轮最值得记住的一条：**"通过 0 / 失败 0" 本身就是可疑信号**。

## 5. 未解决风险

1. **默认档位是 `strict`**，所以接上之后舞台默认恒为 `quiet`——用户不主动放宽防剧透，角色不会有任何动作。这是 52 号"严格防剧透为默认"的直接后果，不是缺陷，但验收时容易被误判。
2. **观察窗口 60 秒是常量**，没有按真实使用调整过。
3. 本轮只判断"有没有刚说过"，不读观察内容；阅读相关性的判断留给后续。

## 6. 回退方法

把 `spoilStrict` 与 `UserObserved` 恒置为 false 即回到本轮之前的行为；两字段都是推导输入，不落库。

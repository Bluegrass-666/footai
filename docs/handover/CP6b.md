# CP6b 交接卡：快照与版本收敛

> 阶段：CP6b（53 号施工设计「Flutter 观赛端与多端降级」CP6b）
> 变更：`openspec/changes/archive/2026-11-29-add-snapshot-version-convergence/`（已归档，主规格已新建 `openspec/specs/snapshot-sync/`）
> 日期：2026-11-29

## 1. 用户结果

- 页面不再"进房读一次就永远不变"。事实每 5 秒重读，比分推进后几秒内更新；版本没变时内容不动，页面上不会抖。
- **迟到的旧回执直接丢弃**：乱序到达的旧版本不会把比分闪回上一秒的数字。
- **版本跳号**（例如 2 → 5）时先显示"正在同步当前状态"并立刻重读一次，不猜中间发生了什么；重读成功后按读到的结果继续。
- **断网**：保留最后一份读到的比赛信息，明确写"最后确认 · 21:05"加上"网络恢复前，这里显示的是最后一份读到的比赛信息"，并给"重新获取"按钮。从未读到过时说"暂不可确认"，绝不显示 `0 : 0`。
- **更正到达**：给一行"比分已更正为 1:1。"，可点"知道了"关掉；同一更正不会重复提示；如果进房时就已经是更正后的状态，不会假装"刚刚更正"。
- **本场结束或删除**：状态变成"已结束 · 不再更新比赛信息"，轮询停止，不再请求快照。
- 五类状态各有自己的话（正在同步 / 已同步 / 最后确认 / 暂不可确认 / 已结束），没有用一个"在线"圆点把它们混成一件好事。

## 2. 改动文件

| 层 | 文件 | 说明 |
|---|---|---|
| 用户端 | `apps/companion_client/lib/match_room/connection_state.dart`（新增） | 五类 `SyncState`、各自文案、`offersRetry`、断网补充说明 |
| 用户端 | `apps/companion_client/lib/match_room/snapshot_store.dart`（新增） | `SnapshotInfo` 与 `fetchSnapshot` 从 `main.dart` 迁入（导出保持引用不变）；`SnapshotStore`：轮询、版本比对、跳号重取、退避、更正提示、结束停轮询 |
| 用户端 | `apps/companion_client/lib/main.dart` | 房间页改用同步器：删掉一次性 `_loadSnapshot()`；注入式 `snapshotStore`（测试用）；事实头改用快照自己的 `updated_at`；新增状态行、更正说明行与"重新获取"；结束/删除/读取到终态时 `markEnded()` |
| 用户端 | `apps/companion_client/test/snapshot_store_test.dart`（新增） | 版本规则表、跳号重取、重取失败、退避序列、更正只提示一次、首读不提示、结束与 dispose 不再请求、五类文案 |
| 用户端 | `apps/companion_client/test/room_connection_test.dart`（新增） | w6 / w8 / w10 的界面断言：暂不可确认不给 0:0、最后确认带时间与重试、更正说明可关闭、结束态不给重试 |
| 门禁 | `scripts/web-scenario.ps1` | 新增 `w6`–`w10`（共 12 条）；`-Case` 支持逗号分隔；报告 `stage` 按用例推导 |
| 门禁 | `scripts/acceptance.ps1` | `ValidateSet` 增加 `CP6b`；CP6a 段改为显式 `-Case w1,w2,w3,w4,w5`（新增 w6–w10 后不再共用 `all`） |
| 文档 | `docs/handover/CP6b.md`（本文件） | 交接卡 |

服务、迁移与 `packages/contracts` 均无改动：`GET /v1/matches/{id}/snapshot` 已返回 `version`、`completeness`、`updated_at`，本轮只消费。

## 3. 命令与结果

```powershell
cd apps/companion_client; flutter analyze
# No issues found

cd apps/companion_client; flutter test
# All tests passed（124 个，其中新增 21 个）

pwsh scripts/web-scenario.ps1 -Case all
# 结果：通过 27 / 失败 0（w1–w10）

FOOTBALL_PRODUCT_DOCS=product/docs pwsh scripts/acceptance.ps1 -Stage CP6b
# 结果：通过 5 / 失败 0 / 未实现 0 / 未配置 0 → 通过
# 报告：docs/acceptance/CP6b-20261129.md

# 回归（任务 4.3）
FOOTBALL_PRODUCT_DOCS=product/docs pwsh scripts/acceptance.ps1 -Stage CP6a   # 通过 4 / 失败 0
FOOTBALL_PRODUCT_DOCS=product/docs pwsh scripts/acceptance.ps1 -Stage CP5a   # 通过 4 / 失败 0
FOOTBALL_PRODUCT_DOCS=product/docs pwsh scripts/acceptance.ps1 -Stage F5     # 通过 13 / 失败 0
```

w6–w10 覆盖：未知场次 404 且界面说"暂不可确认"不给 0:0；连续读取版本相同（读无副作用）且旧回执不覆盖；更高版本被采用；更正只提示一次且首读不提示；跳号回到"正在同步"并重取、重取失败不显示跳号值；快照带可解析的 `updated_at`、轮询失败保留最后确认。

## 4. 未解决风险

1. **连续失败不自动降级到文字优先（design D6）。** 任务卡写的是"连续失败三次 → 进 D2 文字优先"，本轮只实现 D2 的保留部分：退避、可见状态、文字与控制全部可用，**不自动切换用户选的呈现模式**。理由：模式是用户显式选择的结果，自动改它属于产品决策，而负责人还有一条未决问题（"失败回滚是否改为保持更保守状态"）。要在 CP6c 一并定，定了再改 `SnapshotStore` 与房间页两处即可。
2. **轮询间隔 5 秒是估算值，没有实测。** 本机开发的 facts 在同一台机器上，5 秒在真实延迟下没验证过；53 §4.2 只要求"数秒内"。
3. **`lastConfirmed` 用的是本地接收时间，不是快照的 `updated_at`。** 断网时两者可能差几秒；用本地时间是为了说清"这份信息是本地这份"，但用户可能想知道"事实是几点更新的"。若两种时间都要显示，需要再定文案。
4. **状态行没有独立的语义标签。** CP6d 的语义树与播报限流会重新安排这一行；本轮只保证文本存在、不靠颜色表达。
5. **同一状态下只通知一次。** 更正说明出现时状态仍是 `live`（已同步），`_adopt()` 因此显式通知；后续如果加"同一版本不同字段变化"，需要重新检查通知时机。
6. **首次读到的版本没有"跳号"概念。** 进房第一次就读到版本 7 时直接采用；这是对的（快照是全量投影），但与"中发现跳号"两条路径的行为不同，测试已分别覆盖。
7. **`SnapshotInfo` 迁出 `main.dart` 后由 `main.dart` 重新导出。** 若有新代码从 `match_room/snapshot_store.dart` 直接导入会更好；`export` 只是为了让既有测试与页面不必改导入路径。

## 5. 迁移与回退

- 无数据库迁移、无合同变更、无新增端点。同步器只读快照，不写任何事实。
- **回退方法**：删除 `lib/match_room/connection_state.dart` 与 `snapshot_store.dart`，在 `main.dart` 恢复 `SnapshotInfo` 与一次性 `_loadSnapshot()`，删掉状态行与"重新获取"；`scripts/web-scenario.ps1` 去掉 w6–w10，`acceptance.ps1` 去掉 `CP6b` 分支并让 CP6a 改回 `-Case all`。服务端无需回退。

## 6. 本次另有的一次环境清理

`F5` 首次回归时 7 条账本场景全部退出 1：`Reset-FixtureData` 删 fixture 场次时被 5 条 11-26/11-27 遗留的访客会话阻塞（`watch_sessions_match_id_fkey`）。这 5 条都指向 `demo-fixture` 场次且 `expires_at` 已过期（最晚 2026-11-28 02:57），是本地开发库的合成数据，与本轮改动无关。经负责人同意后按 `source_id='demo-fixture' and expires_at < now()` 删除 5 行，F5 重跑 13 / 0 通过。删除语句只覆盖 fixture 场次的过期会话，未触碰 `demo-001` 与任何非 fixture 场次。

## 7. 下一阶段阻塞项

- CP6c（舞台与音频分步入口）依赖本变更放行后开始。
- 风险 1 需要在 CP6c 开工前定：**轮询连续失败后是否自动进入文字优先**。定之前默认行为保持"不自动改模式"。

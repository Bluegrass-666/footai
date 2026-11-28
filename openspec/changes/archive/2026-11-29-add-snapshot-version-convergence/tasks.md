# Tasks

## 1. 合同与术语（先立后建）

- [x] 1.1 确认不新增端点、不改 `packages/contracts`：CP6b 只消费既有 `GET /v1/matches/{id}/snapshot`（`version`、`completeness`、`updated_at` 已存在）；验证：`pwsh scripts/check-contracts.ps1` 通过且本轮无 `packages/contracts` 改动
- [x] 1.2 五类状态命名落成类型：`SyncState { syncing, live, lastConfirmed, unavailable, ended }`，并附每类的用户可见文案；验证：`flutter analyze` 通过，无 `bool connected` 一类布尔

## 2. 快照同步器

- [x] 2.1 新建 `lib/match_room/connection_state.dart`：五类状态与各自文案（"正在同步当前状态" / "已同步 · 时间" / "最后确认 · 时间" / "暂不可确认" / "已结束 · 不再更新比赛信息"（不与页面终态重复））；验证：单测覆盖五条文案，失败文案必须带时间
- [x] 2.2 新建 `lib/match_room/snapshot_store.dart`：`start()` 立即读一次再按间隔轮询（默认 5 秒），`refresh()` 单次读取，`dispose()` 取消计时器；验证：单测断言 dispose 后不再有计时器，且 `start()` 后不重复启动
- [x] 2.3 版本采用规则写在单一方法里：低版本丢弃、同版本不改内容、`> 当前+1` 判跳号、其余采用；验证：表驱动单测覆盖四种情况
- [x] 2.4 跳号处理：置 `syncing` 并立即重取一次；重取成功采用并回 `live`；重取失败保留最后一份快照并转 `lastConfirmed`（与 spec 的"不显示未经读取的中间值"一致）；验证：单测（w9）
- [x] 2.5 失败处理：保留最后一份快照、记录本地接收时间、状态转 `lastConfirmed`，连续失败按 5→10→20→30 秒退避；验证：单测断言间隔序列与时间戳
- [x] 2.6 更正说明：仅当版本推进且完整性由非 corrected/retracted 转入其一，给一行说明并只提示一次；可关闭；验证：单测（w8，含"重复轮询不再提示"与"首读不提示"）
- [x] 2.7 会话结束/删除：`ended` 状态停止轮询；验证：单测 `start()` 后置 ended 不再发请求

## 3. 房间页接入

- [x] 3.1 `lib/main.dart` 的房间页改用同步器，删掉 `_loadSnapshot()` 的一次性读取与 `initState` 里的调用；验证：`flutter analyze` 零警告，进房即有"正在同步"再到"已同步"
- [x] 3.2 事实头下方常驻状态说明行，文案来自 `SyncState`；`lastConfirmed` / `unavailable` 时给"重新获取"按钮；验证：widget 测试（w10）
- [x] 3.3 更正说明行出现在状态说明下方，带关闭入口，且不遮挡控制；验证：widget 测试（w8）
- [x] 3.4 已结束会话不显示重试、不发起轮询；验证：widget 测试 + 单测
- [x] 3.5 保持 CP6a 行为不变：模式派生、控制面、防剧透入口不受影响；验证：既有 `widget_test.dart` 与 `match_room_test.dart` 全绿

## 4. 门禁与证据

- [x] 4.1 `scripts/web-scenario.ps1` 增 `w6–w10`：w6 未知场次 404 → 暂不可确认；w7 连续读取版本相同（读无副作用）；w8/w9 确定性单测；w10 快照带 `updated_at` 且失败路径保留最后确认（单测）；验证：`-Case all` 返回 0（w1–w10）
- [x] 4.2 `acceptance.ps1` 的 `ValidateSet` 增 `CP6b`，接上 `web-scenario.ps1 -Case all` 与客户端测试；验证：`acceptance.ps1 -Stage CP6b` 返回 0
- [x] 4.3 回归：`-Stage CP6a`、`-Stage CP5a`、`-Stage F5` 仍全绿；验证：三份报告通过
- [x] 4.4 写 `docs/handover/CP6b.md`：用户结果、改动文件、命令与结果、未解决风险（含 D6 未自动降级、轮询间隔）、回退方法；验证：五段齐全

## Workflow follow-up

- 归档前跑 `openspec validate add-snapshot-version-convergence`（已通过），再用 `/opsx:archive` 把 delta 并入 `openspec/specs/snapshot-sync/spec.md`。
- 归档提交命名示例：「页面不再把十分钟前的比分当成实时」。
- CP6c（舞台与音频分步入口）依赖本变更放行后开始；D6 的"是否自动降级到文字优先"交由负责人在 CP6c 一并定。

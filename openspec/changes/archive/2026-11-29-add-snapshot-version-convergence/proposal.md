# Proposal

## Why

房间页现在**只在进房时读一次快照**（`lib/main.dart:920`：`if (_snapshot == null) _loadSnapshot();`），之后再不更新。后果是 53 号 §4.2 明令禁止的那一种：比赛已经进球，页面还停在上一次进入时的比分，而用户没有任何办法从界面上分辨"这是实时值"还是"十分钟前的值"。客户端也没有任何连接状态——断网、facts 不可达、版本跳号，全都长得一样，看起来都正常。

53 号 §4.1 要求事实状态与实时状态分开、各有版本与恢复规则，§4.2 规定跳号时回到"正在同步当前状态"而不是猜。CP6a 已经把事实头、控制面与模式选择立起来了，数据层还是只读一次。这一轮把数据层补成"按版本驱动的轮询"，并把五种状态真正显示出来。

## What Changes

- 新增**快照同步器** `lib/match_room/snapshot_store.dart`：轮询 facts 公开快照，按 `version` 决定是否采用，迟到版本丢弃，跳号时回到"正在同步"并重取。
- 新增**五类连接状态** `lib/match_room/connection_state.dart`：`syncing` / `live` / `lastConfirmed` / `unavailable` / `ended`，逐类有自己的可见语言，不用一个"在线"圆点混过去。
- 房间页删掉 `_loadSnapshot` 的一次性读取，改用同步器；事实头下方常驻一行**状态说明**（已确认 · 时间 / 正在同步 / 最后确认 · 时间 / 暂不可确认 / 已结束）。
- 断网保留最后一份快照并标出**本地接收时间**与**重试**入口；不按本地计时器推算场上进度。
- 更正到达时给**一行最小更正说明**，只在版本推进且完整性转入 `corrected` / `retracted` 时出现一次；进房首读不弹更正。
- 会话结束或删除时停止轮询并显示终态，不再刷新。

**明确不做的**：不新增 REST 端点（继续读 `GET /v1/matches/{id}/snapshot`）；不改 `packages/contracts`；不引 WebSocket；不自动改呈现模式；不建时间线。

## Capabilities

### New Capabilities

- `snapshot-sync`: 定义客户端如何用快照 `version` 驱动本场事实呈现——轮询与退避、版本比较、跳号重取、更正说明、最后确认与五类连接状态的可见语言。

### Modified Capabilities

无。`session-snapshot` 描述的是服务端快照内容，本轮只消费它，不改变它；`updated_at` 字段已存在且 `services/facts` 始终返回，无需收紧合同。

## Impact

- **用户端**：新建 `lib/match_room/{snapshot_store,connection_state}.dart`；`lib/main.dart` 的房间页换掉一次性读取并接上状态行与重试；`lib/match_room/fact_header.dart` 不改。
- **服务**：无改动。
- **合同**：无改动。
- **门禁与证据**：`scripts/web-scenario.ps1` 增 `w6–w10`；`acceptance.ps1` 增 `CP6b` 段；新增 `test/snapshot_store_test.dart` 与 `test/room_connection_test.dart`；报告与交接卡。
- **不影响**：事实账本与投影、控制与许可、舞台与语音、删除与墓碑、召回。

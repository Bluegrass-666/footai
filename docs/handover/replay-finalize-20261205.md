# 结束本场后比分停在半路：收束到终场（2026-12-05）

## 现象

「法国 vs 英格兰」的进入前页面显示 **0 : 1**、状态「已结束」；实际终场比分是 4 : 6。
用户结束本场回到列表、再点进进入页，看到的仍是停在半路的比分。

## 根因

进入页的比分来自 facts 的 `match_snapshots`，不是赛程表里的固定字段。

1. 「点击回放」会让 facts **先重置本场**（清空冲突簇、账本与快照，写入 0:0 waiting），
   再按脚本逐事件重放；对真实赛报场也同样生效。
2. 旧版本「结束本场」调用的是 `cancel`：回放停在第一个事件（脚本 `at_minute: 3` 的客队进球）
   就退出，账本停在 0:1。
3. 之后每次结束都没有正在跑的回放，`finish` 直接 404，快照不会被补完，
   进入页就一直显示 0:1。

## 修复

`POST /v1/admin/replays/{match_id}/finish` 现在保证收束到终场：

| 情况 | 行为 |
|---|---|
| 回放正在跑 | 跳过剩余节奏，把剩余事件确认完，并等账本真正落盘再返回（`WaitDone`，最多 2.5 秒） |
| 没在跑，但这场有脚本（被提前取消、进程重启） | 把整份脚本再提交一次；账本按 `operation_id` 唯一键幂等，只补缺失事件 |
| 这场没有脚本 | 404 `replay_not_found`（不变） |

gateway 在结束本场成功后已经调用 `finish`，客户端结束流程会等它返回后再回列表，
因此进入页读到的就是终场比分。

附带修掉 `Runner.Finish` 在锁外读 `st.done` 的数据竞争。

## 契约

- `2.23.0`：`finish` 的行为说明更新，新增 `422 replay_script_invalid` 与 `503 dependency_unavailable`。

## 验证

| 项 | 结果 |
|---|---|
| `go test ./services/facts/...` | 全绿 |
| 新增 `TestReplayAdminFinishWithoutRunningReplayAppliesScript` | 无运行中回放时按脚本补完并返回 202 |
| 新增 `TestReplayAdminFinishUnknownMatch` | 无脚本场次 404 |
| `TestRunnerFinishSkipsWaits` | 增加 `WaitDone` 断言：收束后账本已落盘 |
| `pwsh scripts/check-contracts.ps1` | 25 / 0（2.23.0） |

## 现存脏数据怎么修

已被旧版本停在中途的场次只需要再收束一次（不重置、可重复执行）：

```bash
# GPU 上执行；match_id 取进入页那场，例如 wc2026-fra-eng
curl -sS -X POST http://127.0.0.1:8081/v1/admin/replays/wc2026-fra-eng/finish \
  -H "X-Admin-Token: $REPLAY_ADMIN_TOKEN"
```

执行后 `GET /v1/matches/wc2026-fra-eng/snapshot` 应为 4:6、状态 confirmed；
进入页刷新即可看到终场比分。若列表里那场是回放副本，把 match_id 换成副本的 id。

## 未验证 / 已知

- 修复只在单测层面验证；staging 需要换 facts / gateway 二进制后，按「进入 → 点击回放 → 在第一个进球后结束 → 返回列表 → 再进入」实测一次。
- 回放仍会重置真实赛报场的账本；本次只保证「结束时一定回到终场比分」，没有改成沙箱回放。
- 结束流程仍先取赛后收束文案、再结束本场：若回放在半路被结束，收束文案里的比分是结束那一刻的比分，进入页才是终场比分。是否把收束文案也改成终场，需要产品决定。

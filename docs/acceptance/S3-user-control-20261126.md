# S3 用户控制（垂直切片）验收证据

- 生成时间：2026-11-26
- 工作区：`football-companion`（相对仓库名）
- 范围：进入本场 → 结束本场

## 1. 只读事实接口

```
GET /v1/matches
{"count":1,"matches":[{"match_id":"demo-001","home_team":"测试主队",
 "away_team":"测试客队","kickoff_at":"2026-11-26T18:43:02+08:00","status":"live"}]}

GET /v1/matches/demo-001/snapshot
{"match_id":"demo-001","version":1,"state":"waiting","score_home":null,"score_away":null}

GET /v1/matches/nope/snapshot  → 404
```

待确认状态不返回任何比分，符合"不确定时优先降级"。

## 2. 进入本场

```
POST /v1/watch-sessions   {"match_id":"demo-001"}
201 {"session_id":"5d14a188...","match_id":"demo-001","subject_kind":"guest",
     "state":"active","mode":"quiet","control_version":1,
     "started_at":"2026-11-26T19:05:09+08:00","ended_at":null}
```

## 3. 结束本场

```
POST /v1/watch-sessions/{id}/end
200 {"state":"ended","control_version":2,
     "ended_at":"2026-11-26T19:05:09.661663+08:00"}
```

## 4. 幂等验证（重复结束）

```
POST /v1/watch-sessions/{id}/end   （第二次）
200 {"state":"ended","control_version":2,
     "ended_at":"2026-11-26T19:05:09.661663+08:00"}

ended_at 相同: True
control_version: 2 → 2
```

同一结束动作只生效一次，不产生第二次副作用。

## 5. 结束后读取

```
GET /v1/watch-sessions/{id}
{"state":"ended","control_version":2,"ended_at":"..."}
```

已结束会话不会被读回 active。

## 6. CORS

```
OPTIONS /v1/watch-sessions   Origin: http://localhost:3000
HTTP/1.1 204 No Content
Access-Control-Allow-Origin: http://localhost:3000
```

## 7. 客户端

| 检查 | 结果 |
|---|---|
| `flutter analyze` | No issues found |
| `flutter test` | 3 passed（房间页关键信息、结束态按钮禁用、进入前确认页） |
| `flutter build web --release` | 退出码 0，33 秒 |

## 8. 六服务

```
[PASS] gateway  :8080  health=ok  ready=ready
[PASS] facts    :8081  health=ok  ready=ready
[PASS] companion / realtime / privacy / director 均 PASS
结果：通过 6 / 未通过 0
```

## 9. 控制更新（同日增补）

```
创建   {"state":"active","quiet":true,"text_only":true,"control_version":1}
PATCH  {"quiet":false}                       → 200 {"quiet":false,"control_version":2}
PATCH  {"quiet":true,"expected_version":1}   → 409 version_conflict
PATCH  {"text_only":false}                   → 409 capability_unavailable
POST   .../end                               → 200 {"state":"ended","control_version":3}
PATCH  {"quiet":true}（已结束）               → 409 session_ended
```

客户端：房间页新增「安静看球」开关与「仅文字」固定项；`flutter test` 4 passed，
其中断言"仅文字开关不可改、安静开关可改"。

## 10. 未覆盖

- 浏览器内人工走查（键盘焦点、屏幕阅读器、样式）
- 低动态开关与打断控制
- 刷新后的会话恢复

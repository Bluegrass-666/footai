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

## 10. 浏览器实测走查（Chrome headless，1200×900）

截图：`docs/acceptance/shots/02-entry.png`、`04-quiet-off.png`、`05-ended.png`

| 步骤 | 界面观察 | 数据库/接口 |
|---|---|---|
| 列表 | 横幅、比赛卡、状态"进行中" | `GET /v1/matches` 一致 |
| 进入确认 | 事实状态"比分待确认·暂不显示推测"、模式、退出说明 | 快照 `waiting` |
| 房间 | 控制版本 v1、安静开关开、仅文字只读、结束按钮 | 会话 v1 |
| 关闭安静 | v2 + 如实说明文案 | `quiet=f, v=2` |
| 结束 | "本场已结束"、控件全部禁用、v3 | `ended, v=3` |

控制台零错误。

### 走查发现的两个缺陷

1. **CORS 预检缺 PATCH**：点开关被浏览器拦截。已把 `PATCH` 加入 `Access-Control-Allow-Methods`，
   复测预检通过。curl 不预检，所以接口测试未覆盖到——这是浏览器走查的独有价值。
2. **"仅文字"禁用开关渲染为关闭**：与"已固定开启"矛盾。已改为只读文字行，不再提供可点击控件。

## 11. 续接（刷新与标签恢复）

会话标识写入地址栏 `?session=<id>`，不使用 localStorage。恢复顺序：先核验会话，再补取比赛信息。

| 场景 | 实测结果 | 截图 |
|---|---|---|
| 进入后刷新 | 房间恢复，控制版本沿用 v1，显示"已恢复本场；不会重放之前的内容。" | `07-resumed.png` |
| 结束本场后刷新 | 显示"本场已结束"，开关与结束按钮禁用，版本 v2 | `08-resumed-ended.png` |
| 不存在的会话 id | 地址栏参数被清除，显示"上次的本场已无法恢复" | `09-notfound.png` |

控制台仅有一条预期内的 404（坏会话 id 请求）。

## 12. 低动态与键盘 / 无障碍走查

### 12.1 低动态

`PATCH /controls {"low_motion":true}` → 控制版本 +1；客户端开启后把路由过渡切换为无动画。

### 12.2 纯键盘路径（不使用鼠标）

```
Tab → 比赛卡 → Enter        → 进入前确认页
Tab → 进入陪看 → Enter       → 本场房间（v1）
Tab → 低动态 → Space         → 控制版本 v2，开关翻转
页面错误：无
```

### 12.3 可访问性树（启用 Flutter 语义树后）

```
role=switch  aria-label="安静看球\n它不会主动说话；你开口时才回应"   aria-checked=true
role=switch  aria-label="低动态\n开启后关闭页面切换动画；状态仍以文字表达" aria-checked=false
role=button  "结束本场" / "返回比赛列表"
role=group   本场信息区
```

截图：`12-entry-kbd.png`、`13-room-kbd.png`、`14-low-motion-on.png`、`10-list-a11y.png`

## 13. 未覆盖

- **真实读屏软件未接入**：检查的是可访问性树，不是 NVDA/VoiceOver 的朗读体验
- 列表页 Tab 会经过非交互容器节点（`body`、`flutter-view`），存在焦点噪声
- 焦点环在高对比/深色模式下的可见性未确认
- 打断控制（需要对话回合，尚未实现）
- 真正的消息续接（WebSocket 与游标，属 55 号范围）
- 移动端尺寸与横竖屏

# 回到房间接着看交付（2026-12-05）

变更：`openspec/changes/add-room-resume`。

## 用户结果

没点「结束本场」就离开或刷新，再进同一场：左侧比分栏与上方比分框显示当前已确认比分，
按钮为黄色「继续回看」，点击从当前进度续接、不重置；结束本场后重进回到 0:0 +「点击回放」。

## 实现要点

- 新增只读状态查询：`GET /v1/watch-sessions/{id}/replay`（gateway，会话级）→
  `GET /v1/admin/replays/{match_id}`（facts，管理令牌未出服务端）。
- 返回 `running / elapsed_minutes / speed / duration_minutes / replay_id`；只读，不写库。
- 进场查一次（1 秒超时）；在跑则显示快照当前比分 +「继续回看」，失败按「没有在跑」处理。
- 点击续接复用既有 409 路径，时钟用 `elapsed_minutes` 接上。
- 契约 2.18.0 → 2.19.0。

## 验证

| 项 | 结果 |
|---|---|
| `go test ./packages/gokit/... ./services/facts/... ./services/gateway/...` | 全绿 |
| `flutter test` | 228 项全过 |
| 契约检查 | 25/0 |
| staging 未开跑 | `{"running":false}` |
| staging 在跑 | `running:true`、`elapsed_minutes`、`speed:0.15`、`duration_minutes:90` |

## 已知偏差

- 状态查询与点击之间存在竞态：以点击结果为准（200 从头播、409 续接），查询只影响进场文案。
- facts 重启后注册表清空，状态查询返回 false，按「没有在跑」处理。

## 回退

前端不查询即可回到旧行为；服务端只读接口保留无副作用。

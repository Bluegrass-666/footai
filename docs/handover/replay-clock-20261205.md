# 舞台比赛时钟交付（2026-12-05）

变更：`openspec/changes/add-replay-clock`。

## 用户结果

点「点击回放」后，舞台右上角出现黑框，按本场真实倍速走比赛时间；90 分钟场次
10 分钟走完 90:00，120 分钟场次走完 120:00；终场停住，结束/删除本场立即隐藏；
未点回放不显示。

## 实现要点

- 契约 2.18.0：启动成功响应增加 `speed`（比赛分钟/真实秒）与 `duration_minutes`；
  已在进行中的 409 另带 `elapsed_minutes`，客户端据此从当前进度起走。
- 数值都来自脚本本身；客户端不推算、不猜倍速，缺字段就隐藏时钟。
- 客户端按「点击时刻 + 已过真实秒数 × speed」计算，500ms 刷新一次；终场结语播完、
  结束本场、会话结束时不显示。
- 读屏标签：「比赛第 X 分钟」。

## 验证

| 项 | 结果 |
|---|---|
| `go test ./packages/gokit/... ./services/facts/... ./services/gateway/...` | 全绿 |
| `flutter test` | 226 项全过 |
| `pwsh scripts/check-contracts.ps1` | 25/0 |
| staging 200 响应 | 带 `speed`、`duration_minutes` |
| staging 409 响应 | 带 `speed`、`duration_minutes`、`elapsed_minutes`≈0.95 |
| 服务版本 | gateway / facts `contract_version=2.18.0` |

## 已知偏差

- 时钟以「点击那一刻」为起点，误差来自点击延迟（<1s）；不做逐事件对齐。
- 后台标签页定时器会被浏览器节流，但显示按「起点 + 时间差」计算，回前台立刻对齐。

## 回退

前端不渲染时钟即可（隐藏）；服务端字段保留不影响旧客户端。

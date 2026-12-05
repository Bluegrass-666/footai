# 回放前重置本场交付（2026-12-05）

变更：`openspec/changes/add-replay-reset`（A 方案：演示库直接删除，不留墓碑）。

## 用户结果

进入任意一场点「点击回放」，房间从 0:0 开始，按 10 分钟脚本推进到终场；同一场可以反复点播，
每次都从头开始。四场脚本已统一到 10 分钟（120 分钟的比赛 speed 0.2，90 分钟的比赛 0.15）。

## 实现要点

- `REPLAY_RESET_BEFORE_START`（默认 false）控制重置；关闭时行为与 `add-replay-admin` 完全一致。
- 重置在**占住运行位之后、开始播放之前**执行，因此并发请求先拿到 `409`，不会清空正在播放的账本。
- 单事务、表名硬编码白名单：只删 `conflict_clusters` / `fact_ledger_entries` / `match_snapshots`
  的该场行，再插入 `waiting` 快照；失败返回 `503 reset_failed` 且不启动回放。
- 契约升到 `2.17.0`（行为说明与错误码，请求/响应不变）。

## 验证

| 项 | 结果 |
|---|---|
| `go test ./packages/gokit/... ./services/facts/... ./services/gateway/...` | 全绿 |
| `pwsh scripts/check-contracts.ps1` | 25/0 通过 |
| 单测：重置范围与顺序、失败中止、SQL 白名单 | 通过 |
| 单测：钩子只执行一次、失败释放槽位、重复启动不重置 | 通过 |
| 单测：handler 成功/失败/开关关闭三条路径 | 通过 |
| staging：点播前 v10/18 条 → 启动后立刻 v1 waiting/0 条 | 通过 |
| staging：播放中重复点播 → 409，且版本**没有**回到 1 | 通过 |
| staging：播放完（v10、4:0）再次点播 → 又是 v1 waiting | 通过 |
| 服务版本 | facts 与 gateway 均为 `contract_version=2.17.0` |

## 部署状态

- facts / gateway 已换 2.17.0 二进制，旧版备份 `/hy-tmp/fc/bin.bak-217`
- `.env.staging` 已加 `REPLAY_RESET_BEFORE_START=true`
- 前端本次未改（速度来自脚本，客户端不传 speed）

## 风险

- **重置不可恢复**：演示库专用，生产 MUST NOT 开启；运行手册已写明边界。
- 重置与播放之间是同步衔接，事务提交后立即启动；房间本来就显示 0:0，空窗不可见。
- 单实例假设（沿用 `replay-control`）。

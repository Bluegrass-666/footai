# 受控回放入口交付（2026-12-05）

变更：`openspec/changes/add-replay-admin`（规格另见 `proposal.md` / `design.md`）。

## 用户结果

房间顶部「点击回放」不再只是改界面状态：点击后经 gateway 启动本场回放，比分随事件推进；
重复点击不会追加操作；启动失败回到黄点并提示。

## 实现要点

- 契约 `2.16.0`：`POST /v1/watch-sessions/{id}/replay`（gateway）与 `POST /v1/admin/replays`（facts）。
- facts：脚本索引（按 `match_external_id`，拒绝逃逸符号链接）＋进程内单飞运行器（并发上限 2）。
- gateway：会话级入口，校验 `X-Watch-Session`，用服务端令牌转发；客户端不接触令牌。
- 开关 `REPLAY_ADMIN_ENABLED` 默认 `false`；未开启时不注册路由（404）。
- 客户端：`idle(黄) → playing(绿) → ended(红)`；`409` 视为「进行中」。

## 验证

| 项 | 结果 |
|---|---|
| `go test ./packages/gokit/... ./services/facts/... ./services/gateway/...` | 全绿 |
| `flutter analyze` / `flutter test` | 干净 / 219 项全过 |
| `pwsh scripts/check-contracts.ps1` | 25/0 通过 |
| 公开产物检查 | `build/web` 中 `REPLAY_ADMIN_TOKEN` 命中 0 |
| staging 管理端点 | 无令牌 401、未知场次 404、dry_run 200、启动 200、重复 409 |
| staging 会话入口 | 缺会话头 400、不一致 404、启动 200、重复 409 |
| 幂等核对 | 同一脚本再次回放，账本条目数不变（9 条操作 → 18 行候选+确认，无新增） |

## 部署状态（演示环境）

- facts / gateway 已换 2.16.0 二进制，旧版备份 `/hy-tmp/fc/bin.bak-216`
- `.env.staging` 已加 `REPLAY_ADMIN_ENABLED=true`、`REPLAY_ADMIN_TOKEN`、`REPLAY_FIXTURES_ROOT`
- fixtures 已同步到 `/opt/fc-src/scripts/fixtures`（含 `wc2026-fra-eng-live20`）
- 前端已发版（按演示入口的 8 个 `dart-define` 构建）

## 未做 / 风险

- 停止回放与进度查询未做（首版范围）。
- 注册表只在内存：服务重启后「进行中」丢失，再次点击会作为新回放启动。
- 回放结束后的红色「已结束」仍由终场结语播完 10 秒触发；若该场没有结语，状态会停在「进行中」。
- 单实例假设；多实例部署需要分布式单飞。

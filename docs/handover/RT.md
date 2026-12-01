# RT 交接：实时同步、续接与降级

- 日期：2026-12-01
- 变更：`openspec/changes/add-realtime-sync`
- 门禁：`pwsh scripts/acceptance.ps1 -Stage RT4 -ProductDocsRoot product/docs` → 4 通过、0 失败（报告：`docs/acceptance/RT4-20261201.md`）

## 已交付

| 阶段 | 交付 | 证据 |
|---|---|---|
| P1 | OpenAPI 1.19.0、`packages/contracts/realtime/`、`FEATURE_REALTIME`、gateway 票据（Redis 60 秒、一次性、限速）、realtime 握手与主题授权、Flutter 最小客户端 | `acceptance -Stage RT1`；`scenario-rt1` 11 项 |
| P2 | 会话级 watcher、统一信封与订阅序号、快照基线 → 确认 → 增量、客户端去重与跳号 | `acceptance -Stage RT2`；`scenario-rt2` 9 项 |
| P3 | 60 秒续接窗口、`resume_ok`/`RESUME_SNAPSHOT_REQUIRED`/`SESSION_ENDED`、退避 1/2/4/8/16 秒与上限 6 次、结束/删除关闭 | `acceptance -Stage RT3`；`scenario-rt3` 10 项 |
| P4 | `/v1/realtime/health` 计数摘要、订阅与消息限频、开关关闭回落、运行手册 | `acceptance -Stage RT4`；`scenario-rt4` 7 项 |

开关默认 `false`；关闭时票据路由不存在，客户端每 5 秒轮询快照的行为与变更前一致。

## 已运行

- `acceptance -Stage RT1`、`RT2`、`RT3`、`RT4`（均带 `-ProductDocsRoot product/docs`）全部通过。
- `scenario-rt1` 11 项、`rt2` 9 项、`rt3` 10 项、`rt4` 7 项。
- `go test ./services/realtime/...` 与 `./packages/gokit/...` 通过。
- 客户端：`flutter analyze` 无问题；`flutter test` 204 项通过（实时客户端 14 项）。
- `check-contracts.ps1` 25/25；`check-defaults.ps1` 0 阻断。

## 未运行 / 未证实

- **动作类实时投递不存在**：本轮实时通道只送快照、控制与更正。交付门因此只作用于状态类内容；舞台/声音动作的取消仍由 director 的既有取消矩阵负责（SP 已交付）。
- **跳号收敛率是客户端指标**：服务端 health 只暴露 `resume_snapshot_required`、`version_regressions` 与计数，不计算比率；客户端去重与缺口处理由 flutter test 覆盖。
- **容量未压测**：每会话 1 秒 watcher 的负载、单实例连接上限没有数字；多实例水平扩展不支持。
- **无身份认证**：票据只绑定会话与主题，持有会话标识即可申请；待身份切片收紧。
- **续接窗口只在内存**：进程重启后所有游标失效，客户端回到快照；场景未专门覆盖重启。
- **后台恢复只有接线**：`didChangeAppLifecycleState` 会刷新快照并尝试续接，但没有组件级测试；麦克风与自动声音的强制关闭依赖既有控制，不另行验证。
- **可丢弃呈现类消息未实现**：相关“不补发”规则目前为空转。

## 回退

1. 关闭 `FEATURE_REALTIME` 并重启 gateway 与 realtime：票据路由消失，客户端静默回到轮询。
2. 票据 60 秒自然过期，无需清理 Redis；无数据库迁移。
3. 客户端回退：移除 `RealtimeClient` 接线即恢复纯轮询。

## 待决

- 用事件总线替代每秒 watcher，缩短延迟并降低上游读放大。
- 把舞台/声音动作接入实时通道后，再把交付门扩到动作取消。
- 身份切片落地后收紧票据的主体绑定。
- 容量数字与多实例方案留到有真实连接量的阶段。

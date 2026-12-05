# Tasks

## 1. 合同与服务端

- [x] 1.1 契约：两个回放入口的 200 响应增加 `speed`（number）与 `duration_minutes`（int），版本升到 2.18.0。验证：`pwsh scripts/check-contracts.ps1` 通过。
- [x] 1.2 facts 启动响应填充 `speed` 与 `duration_minutes`（取脚本最后一个事件的分钟数）。验证：单测断言字段来自脚本，且 409 响应不变。
- [x] 1.3 gateway 透传确认：响应体原样返回，不裁剪新字段。验证：gateway 单测断言 200 响应含两个字段。

## 2. 客户端时钟

- [x] 2.1 舞台右上角新增时钟：`playing` 时按「点击时刻 + 已过秒数 × speed」显示 `MM:SS`；`ended`、结束本场、删除时隐藏；未点回放不显示。验证：widget 测试覆盖显示、停住、隐藏。
- [x] 2.2 缺少 `speed`/`duration_minutes` 时隐藏时钟，不猜倍速。验证：widget 测试断言字段缺失时无时钟。
- [x] 2.3 读屏：暴露「比赛第 X 分钟」。验证：无障碍测试断言语义标签。

## 3. 验收与回归

- [x] 3.1 `go test ./services/facts/... ./services/gateway/...` 与 `flutter test` 全绿。验证：输出留档。
- [x] 3.2 staging 演练：点回放后时钟从 00:00 走到 90:00/120:00，终场停住，结束本场立即消失；409 时从当前进度起走。验证：截图与时间记录。
- [x] 3.3 交接记录：字段来源、已知偏差（点击延迟、后台节流）、回退方式。验证：文档可执行。

## Workflow follow-up

- 评审通过后归档，并把 `replay-clock` 与 `replay-control` 的 delta 合并回主规格。

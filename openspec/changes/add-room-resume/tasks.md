# Tasks

## 1. 合同与只读接口

- [x] 1.1 契约：新增 `GET /v1/watch-sessions/{id}/replay`（gateway）与 `GET /v1/admin/replays/{match_id}`（facts），版本升到 2.19.0。验证：`pwsh scripts/check-contracts.ps1` 通过。
- [x] 1.2 facts：注册表暴露只读状态（running、elapsed_minutes、speed、duration_minutes），新增查询端点，不改任何状态。验证：单测覆盖在跑/不在跑/未知场次。
- [x] 1.3 gateway：新增会话级查询入口，校验 `X-Watch-Session`，令牌留在服务端。验证：单测覆盖成功、缺会话头、facts 不可达。

## 2. 客户端

- [x] 2.1 进场查询回放状态：在跑则显示快照当前比分、按钮「继续回看」；不在跑或查询失败显示 0:0 +「点击回放」。验证：widget 测试覆盖两种状态与超时退回。
- [x] 2.2 点击续接：在跑时点击走 409 路径并用 elapsed_minutes 接上时钟，不重置。验证：widget 测试断言时钟从非零开始、比分保持。

## 3. 验收与回归

- [x] 3.1 `go test ./services/facts/... ./services/gateway/...` 与 `flutter test` 全绿。验证：输出留档。
- [x] 3.2 staging 演练：回放进行中刷新与返回列表再进，比分与按钮正确；结束本场后重进为 0:0。验证：截图与时间记录。
- [x] 3.3 交接记录：只读接口、竞态处理、回退方式。验证：文档可执行。

## Workflow follow-up

- 评审通过后归档，并把两个 delta 合并回主规格。

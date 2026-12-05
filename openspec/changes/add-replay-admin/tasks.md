# Tasks

## 1. 合同与配置

- [ ] 1.1 在 `packages/contracts/openapi/openapi.yaml` 增加 `POST /v1/admin/replays`（facts）与 `POST /v1/watch-sessions/{id}/replay`（gateway），写明请求/响应与错误码 `admin_token_required` / `replay_not_found` / `replay_script_invalid` / `replay_in_progress` / `replay_limit_reached`；`info.version` 升到 `2.16.0`。验证：`pwsh scripts/check-contracts.ps1` 通过。
- [ ] 1.2 在 `packages/gokit/config` 增加 `REPLAY_ADMIN_ENABLED`（未设置视为 `false`，非布尔拒绝启动）与 `REPLAY_ADMIN_TOKEN`（开关为真时必填）。验证：单测覆盖缺省、非法布尔、开关开启但令牌为空。
- [ ] 1.3 在 `packages/gokit/buildinfo` 与契约 README 登记 `2.16.0` 条目。验证：`go test ./packages/gokit/...` 通过，`/version` 返回新版本。

## 2. 服务端（facts）

- [ ] 2.1 在 `services/facts/internal/replay` 增加脚本索引：扫描 `<fixturesRoot>/*/events.json`，按 `match_external_id` 建立索引，路径必须仍在 fixtures 根内（拒绝符号链接逃逸），`Parse` 失败的脚本不进入索引。验证：单测覆盖命中、未命中、逃逸路径、非法脚本。
- [ ] 2.2 增加回放注册表与运行器：按 `match_id` 单飞，运行中重复启动返回 `409 replay_in_progress` 并带同一 `replay_id`；全局同时在跑上限默认 2，超出返回 `409 replay_limit_reached`；每批提交沿用 20 秒超时并在失败时释放槽位。验证：单测用假 store 覆盖并发、幂等、上限与失败释放。
- [ ] 2.3 注册 `POST /v1/admin/replays`：开关未开不注册（`404`）、令牌缺失/错误 `401`、未知场次 `404`、脚本非法 `422`、成功 `200`；请求体只接受 `match_id`、`speed`、`dry_run`。验证：HTTP 单测覆盖五种结果，并断言带路径字段的请求不会读到库外文件。
- [ ] 2.4 日志只记录 `match_id`、`replay_id` 与结果，不记录请求体。验证：单测断言日志行不含请求体字段。

## 3. 网关

- [ ] 3.1 注册 `POST /v1/watch-sessions/{id}/replay`：校验 `X-Watch-Session` 与路径一致（不一致 `400 session_required`），用服务端 `REPLAY_ADMIN_TOKEN` 调用 facts 管理端点；开关关闭时不注册（`404`）。验证：HTTP 单测用假 facts 覆盖成功、缺会话头、开关关闭、facts 返回 409 透传。
- [ ] 3.2 确认公开产物不含管理令牌：构建后对 `build/web` 做字符串检查，`REPLAY_ADMIN_TOKEN` 的值不得出现。验证：检查命令输出为空。

## 4. 客户端

- [ ] 4.1 房间顶部回放按钮接入 gateway 入口：点击进入 `playing`（绿），启动成功或 `409 replay_in_progress` 都视为进行中；其它失败回到 `idle`（黄）并给一条文字提示；终场结语播完 10 秒进入 `ended`（红）。验证：widget 测试覆盖成功、409、网络失败、终场计时。
- [ ] 4.2 按钮补齐读屏语义：`idle` 时是按钮并读作「点击回放本场」，进行中/已结束时不再是按钮。验证：无障碍测试断言标签与 `button` 语义。

## 5. 验收与回归

- [ ] 5.1 跑 `go test ./services/facts/... ./services/gateway/... ./packages/...` 与 `flutter test`，全绿。验证：命令输出留档。
- [ ] 5.2 staging 演练：开关关闭时两个新路由均 404；开启后无令牌 401、正确令牌 200、重复启动 409 带同一 `replay_id`、未知场次 404。验证：记录请求与响应。
- [ ] 5.3 在 `operations/runbooks` 增加一节（开关、令牌、fixtures 目录、回退步骤），并在 `docs/handover` 记录本次验收。验证：文档命令按原样可执行。

## Workflow follow-up

- 验收通过后在项目评审确认下归档本变更。
- 归档后核对主规格 `replay-control`、`api-contract`、`fact-stream-ingestion` 的合并结果。

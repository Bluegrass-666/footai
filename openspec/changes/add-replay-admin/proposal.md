# Proposal

## Why

演示时启动回放必须 SSH 登录服务器执行 `replay-stream`。评委面前不能露出运维操作，
连续展示四场时每次都要人工敲命令，既慢又容易出错。需要在房间里一键启动本场回放，
同时不能因此打开「接受任意路径或命令」的口子。

## What Changes

- 新增管理端点 `POST /v1/admin/replays`：按 `match_id` 启动本场回放，可选
  `speed` 与 `dry_run`，返回 `replay_id`、`match_id`、`started_at`。
- **脚本来源由服务端解析**：`match_id` → `scripts/fixtures/<dir>/events.json` 白名单，
  只读仓库内路径；请求体不接受路径、命令或任意文件。
- **单场单飞且幂等**：同一场次已有回放在跑时，重复启动 MUST NOT 追加操作，返回
  `409 replay_in_progress` 并带上同一个 `replay_id`；客户端把它当作「已在进行中」处理。
  回放并发有上限（默认 2 场），超过时同样返回 `409`。
- 新增开关 `REPLAY_ADMIN_ENABLED`（默认 `false`）与令牌 `REPLAY_ADMIN_TOKEN`：
  未开启、非受控环境或令牌不符时路由**不注册**，一律 `404`，不暴露端点存在。
- **令牌不进入客户端**：客户端只调用 gateway 的会话级入口
  `POST /v1/watch-sessions/{id}/replay`；由 gateway 在服务端持有并携带管理令牌去调用
  facts 的管理端点。公开的 Web 产物里 MUST NOT 出现管理令牌。
- 客户端：房间顶部「点击回放」点击后调用 gateway 入口；成功变绿「进行中」，
  `409 already running` 同样视为进行中；失败回退黄点并给文字提示；终场结语播完 10 秒
  变红「已结束」。
- 契约 `2.15.0` → `2.16.0`（纯新增路径，向后兼容）。
- 服务端日志只记 `match_id`、`replay_id` 与结果，不记请求体。

首版只做「启动 + 幂等」，不做停止、不做进度查询——停止仍由进程生命周期与
`match_end` 自然收束。

## Capabilities

### New Capabilities

- `replay-control`: 受控启动回放的管理入口：脚本白名单解析、单飞与幂等、开关与令牌、
  可解释的失败分类。

### Modified Capabilities

- `api-contract`: 管理端点的注册规则从「仅 `APP_ENV=local`」扩展为「显式开关 + 令牌，
  默认不注册且返回 `404`」；契约版本升到 `2.16.0` 并登记新路径。
- `fact-stream-ingestion`: 回放只能经受控入口启动；脚本路径 MUST 由服务端按 `match_id`
  白名单解析，MUST NOT 来自调用方提供的路径。

## Impact

- `packages/contracts/openapi/openapi.yaml`：新路径、错误码、版本号。
- `services/gateway`：新增会话级回放入口，持有管理令牌并转发到 facts；客户端不接触令牌。
- `services/facts`：`cmd/facts` 注册受控路由；复用 `internal/replay` 与 `store.ApplyCandidates`；
  `internal/replay` 只增加「按 match_id 解析脚本」的纯函数，不改候选语义。
- `packages/gokit/config`：新增开关与令牌读取与校验；默认 `false`。
- `apps/companion_client`：房间回放按钮调用端点、失败回退与提示、读屏标签。
- `operations/runbooks`：开关、令牌、白名单目录的配置与回退说明。
- `docs/acceptance`、`docs/handover`：验收记录与交接。

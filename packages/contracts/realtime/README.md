# 实时通道合同

定义用户端与实时服务之间、OpenAPI 之外的那一层：握手头、信封与控制消息。领域事件仍在
`packages/contracts/events/events.md`；这里只描述连接内的消息，不新增事件名。

## 目的

让客户端能在不确定网络上先拿到当前状态，再按订阅序号接收变化；并让“到达”与“应当呈现”
分开：状态关键消息要确认，可丢弃呈现过期即静默。

## 连接

1. `POST /v1/realtime/tickets`（见 OpenAPI，`FEATURE_REALTIME` 关闭时 404）返回一次性票据。
2. 客户端连接 `REALTIME_BASE_URL/v1/connect`：优先带 `X-Realtime-Ticket: <ticket>`
   握手头；浏览器无法附加自定义头时，用查询参数 `?ticket=<ticket>`。
   票据 60 秒过期、单次使用；不得写进 Cookie 或长期存储。
3. 服务返回 `connection_ready`；客户端再逐主题发送 `subscribe`。

连接与订阅状态只存在于进程内；服务重启后所有游标失效，客户端回到快照。

## 文件

| 文件 | 内容 |
|---|---|
| `envelope.schema.json` | 统一信封：`message_id`、`topic`、`subscription_id`、`sequence`、三套版本与时效 |
| `control.schema.json` | `connection_ready`、`subscribe`、`snapshot`、`snapshot_ack`、`resume`、`ack`、`error` |

## 主题

只允许四个会话级主题：

- `watch_session.snapshot_changed`
- `watch_session.control_changed`
- `watch_session.correction`
- `voice_turn.capture_changed`

订阅超出票据白名单或其它会话的主题一律 `TOPIC_NOT_ALLOWED`，连接不扩大范围。

## 续接

断线后新连接可发送 `resume`（旧 `subscription_id`、`last_sequence` 与已见版本）。服务端在 60 秒窗口内保留订阅与最近 64 条信封：

- `resume_ok`：缺口仍在缓冲内，先补发再继续；
- `RESUME_SNAPSHOT_REQUIRED`：游标过旧或未知，客户端重取快照并重新订阅；
- `SESSION_ENDED`：会话已结束或删除，停止重连。

窗口只存在于进程内存，重启即失效。

## 确认与丢弃

- 状态关键与任务关键消息：客户端完成范围核验、版本比较与本地应用后回 `ack`。
- 可丢弃呈现：不补发，过期即静默；不得承载事实结论、用户控制、删除确认或退出路径。

## 错误码

`TICKET_EXPIRED`、`TOPIC_NOT_ALLOWED`、`RESUME_SNAPSHOT_REQUIRED`、`SESSION_ENDED`、
`CONTROL_VERSION_STALE`、`DELIVERY_CANCELLED`、`RATE_LIMITED`、`PROTOCOL_INVALID`。

## 版本

这两个 schema 随 `buildinfo.ContractVersion` 一同升级。新增字段必须向后兼容；删除或改义
必须升主版本并更新本说明。

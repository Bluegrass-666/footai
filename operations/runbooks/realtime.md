# 运行手册：实时通道

适用版本：契约 1.20.0，`FEATURE_REALTIME` 默认 `false`。

## 启动与关闭

实时能力由开关决定，默认关闭。关闭时票据路由与握手都不存在，客户端继续每 5 秒轮询快照。

```powershell
# 本地启动依赖
docker compose --env-file .env.local -f infrastructure/compose/compose.yaml up -d postgres redis

# 打开实时（两个服务都要带同一个开关）
$env:FEATURE_REALTIME = 'true'
$env:REDIS_URL = 'redis://localhost:6379/0'
go -C services/gateway run ./cmd/gateway          # GATEWAY_ADDR=127.0.0.1:8080
go -C services/realtime run ./cmd/realtime        # REALTIME_ADDR=127.0.0.1:8083
```

必要环境变量：`APP_ENV=local`、`POSTGRES_DSN`、`REDIS_URL`、`FEATURE_REALTIME`、`GATEWAY_BASE_URL`（realtime 用）、`FACTS_BASE_URL`（gateway 用）、`REALTIME_BASE_URL`（gateway 返回的连接地址）。

关闭：把 `FEATURE_REALTIME` 设为 `false`（或删掉）并重启两个服务；已建立的连接在下一次复核时关闭。

## 健康与观测

```powershell
Invoke-RestMethod http://127.0.0.1:8083/v1/realtime/health
```

返回计数：`connections_total`、`connections_active`、`connections_rejected`、`topics_allowed`、`topics_denied`、`resume_ok`、`resume_snapshot_required`、`sessions_closed`、`rate_limited`、`version_regressions`。只含元数据，不含会话、主题名单或消息内容。

`/readyz` 会检查 Redis；Redis 不可达时返回 503，但已建立的连接与 HTTP 快照路径不受影响。

## 票据与 Redis

- 键：`rt:ticket:<ticket>`，值只含会话、主题与过期时间，TTL 60 秒，一次性消费（`GETDEL`）。
- 限速键：`rt:rate:ticket:<session>:<分钟>`，每会话每分钟 6 次。
- 不持久化：Redis 重启或 key 过期即失效；连接状态、序号与续接窗口只在 realtime 进程内存中，重启后客户端必须重取快照。
- 排障时可以看键数量与 TTL，**不要把票据原文写入工单或日志**。

```bash
docker compose exec redis redis-cli --scan --pattern 'rt:ticket:*' | wc -l
```

## 常见现象

| 现象 | 可能原因 | 处理 |
|---|---|---|
| 票据接口 404 | 开关未开或 gateway 未重启 | 检查 `FEATURE_REALTIME` 并重启 |
| 票据 429 | 同一会话一分钟内申请超过 6 次 | 客户端退避；检查是否每轮都重新申请 |
| 握手 401 `TICKET_EXPIRED` | 票据过期、已用或不属于该会话 | 重新申请一次；不要重放 |
| 订阅 `TOPIC_NOT_ALLOWED` | 主题不在票据白名单或会话不匹配 | 停止订阅，不要枚举其它主题 |
| `RESUME_SNAPSHOT_REQUIRED` | 断线超过 60 秒或缺口超出 64 条 | 客户端重取快照并重新订阅 |
| `SESSION_ENDED` | 会话结束或删除 | 客户端停止重连，回到结束页 |
| `RATE_LIMITED` | 单连接每秒消息过多或订阅超过 4 个 | 退避；保留文字与结束入口 |
| health 中 `version_regressions` 增长 | 上游快照版本倒退 | 检查 facts 投影与写入顺序 |

## 回退

1. 关闭 `FEATURE_REALTIME` 并重启 gateway 与 realtime。
2. 客户端收到 404 后静默回到轮询，不需要更新客户端。
3. 无需清理 Redis：票据 60 秒自然过期。
4. 代码级回退按变更文件清单撤销；本轮没有数据库迁移。

# compose — 本地编排

## 目的

让每位新成员从空工作区启动一致的最小依赖（PostgreSQL + Redis），而不是依赖私人机器状态。

**不解决**：生产拓扑、容量、外部供应商接入。

## 合同

- 服务名固定：`postgres`、`redis`、`migrate`。
- 全部端口绑定 `127.0.0.1`；镜像固定主版本（`postgres:16-alpine`、`redis:7.4-alpine`）。
- 卷名 `football_companion_pgdata`，仅本机开发。
- `migrate` 为 `profiles: [migrate]` 的一次性任务，只做结构初始化。
- 外部事实、模型、实时与人工支持一律以显式不可用状态表示，不在此声明。

## 场景验收

| 情境 | 期望 |
|---|---|
| 启动 | `compose ps` 中 postgres 与 redis 为 healthy |
| 连接 | `pg_isready` 接受连接；`redis-cli ping` 返回 `PONG` |
| 端口占用 | 报错并提示改用批准端口，不强制结束不明进程 |
| 停止 | `compose down` 后容器消失，卷保留 |
| 清理 | 先 `compose ps` / `docker volume ls` 确认归属，再按批准流程删除 |

## 运行入口

```powershell
docker compose config
docker compose --env-file .env.local -f infrastructure/compose/compose.yaml up -d
docker compose -f infrastructure/compose/compose.yaml ps
docker compose -f infrastructure/compose/compose.yaml down
```

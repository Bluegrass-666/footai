# S1 本地依赖验收证据

- 生成时间：2026-11-26
- 工作区：`football-companion`（相对仓库名）
- 执行者：施工方（AI 协作）

## 1. 启动与健康

```
NAME                            IMAGE                SERVICE    STATUS                   PORTS
football-companion-postgres-1   postgres:16-alpine   postgres   Up (healthy)             127.0.0.1:5432->5432/tcp
football-companion-redis-1      redis:7.4-alpine     redis      Up (healthy)             127.0.0.1:6379->6379/tcp
```

`dev-up.ps1` 退出码 0。

## 2. 版本与连通

| 检查 | 输出 |
|---|---|
| `psql --version` | `psql (PostgreSQL) 16.16` |
| `redis-server --version` | `Redis server v=7.4.12` |
| `pg_isready -U app -d football_companion` | `/run/postgresql:5432 - accepting connections`（退出码 0） |
| `redis-cli ping` | `PONG` |

## 3. 迁移

```
BEGIN
CREATE SCHEMA
CREATE TABLE
INSERT 0 1
COMMENT
COMMIT
```

```
 version |              description              |          applied_at
---------+---------------------------------------+-------------------------------
 0001    | init: schema app + migration registry | 2026-11-26 09:31:03.687672+00
(1 row)
```

```
 Schema |       Name        | Type  | Owner
--------+-------------------+-------+-------
 app    | schema_migrations | table | app
(1 row)
```

## 4. 清理演练（只读）

```
清理演练 —— 模式：演练（只读）
容器（项目 football-companion）：2 个
数据卷（前缀 football_companion*）：1 个
  - football_companion_pgdata
镜像（名称含 football-companion）：0 个
[DRY-RUN] 未执行任何删除。
```

退出码 0，无任何副作用。

## 5. 安全闸

`dev-down.ps1 -Volumes`（缺少 `-Force`）：

```
[STOP] -Volumes 会删除数据卷，必须同时给出 -Force。
```

退出码 2（预期）。

## 6. 停—起往返

`dev-down.ps1` → 容器与网络移除、卷保留（退出码 0）；
`dev-up.ps1` → 两容器重新 healthy（退出码 0）；
复核 `select count(*) from app.schema_migrations where version='0001'` → `1`，数据随卷保留。

## 7. 未覆盖项

- `/readyz` 返回 503 的降级验证：依赖服务尚未实现，推迟到 S2。
- 卷删除路径（`-Execute -IncludeVolumes`）：仅验证了守卫逻辑，未真正删除。

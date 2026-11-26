# gokit — 共享 Go 模块

> 设计决策 D1（`../5.AI Coding工程实践/44-环境搭建与项目骨架-施工设计.md` §2.3）：六个服务各写一套健康、配置与日志必然产生六份漂移副本，因此收敛为一个共享模块。

## 目的

让六个服务在**健康契约、配置校验、构建信息、日志格式、HTTP 生命周期**上完全同构。

**不解决**：任何业务能力。`gokit` 里出现领域词汇即视为设计错误。

## 合同

```
gokit/
├─ config/       环境变量加载与校验、能力开关解析
├─ health/       Registry + /healthz /readyz /version 三个 Handler
├─ buildinfo/    版本变量（-ldflags 注入）
├─ logging/      slog JSON handler、request id
└─ httpserver/   监听、超时、优雅退出、仅本机绑定
```

**行为约定**

| 包 | 必须保证 |
|---|---|
| `config` | 缺失或非法 `APP_ENV` → 退出码 2；`FEATURE_*` 未设置视为 `false`，非布尔值拒绝启动；非 local 环境出现 `.invalid` 或 `replace-with-` → 拒绝启动 |
| `health` | `/healthz` 不查依赖；`/readyz` 可返回 503 并列出失败项；`/version` 不输出密钥、用户数据、安装路径 |
| `buildinfo` | `version` 默认 `0.1.0-dev`，由链接期注入 |
| `logging` | JSON 行，字段固定；**不记录请求体、查询文本、语音片段** |
| `httpserver` | 默认绑定 `127.0.0.1`；绑定非回环地址需显式配置并告警；SIGINT/SIGTERM 5 秒内退出 |

**依赖限制**：本模块只允许标准库；数据库驱动由各服务自行引入。

## 场景验收

| 情境 | 期望 |
|---|---|
| 缺 `APP_ENV` | 拒绝启动，日志给出允许值 |
| `FEATURE_X=yes` | 拒绝启动 |
| postgres 停止 | `/readyz` 503 列失败项，`/healthz` 仍 200 |
| 外部能力为占位值 | 启动成功，`/version` 标记 `configured=false` |
| 收到 SIGTERM | 5 秒内完成退出，日志无用户内容 |

## 运行入口

```powershell
go build ./packages/gokit/...
go test ./packages/gokit/...
```

# football-companion

面向成年足球观众的数字球友陪看服务——**单工作区、多应用与共享契约结构**（44 号 §4.1）。

用户可选择安静、文字、低动态或更热闹的本场体验；在需要时主动提问、查看已确认的比赛状态、管理自己明确保存的偏好与提醒，并随时自然结束。角色可以有稳定的足球审美和有限反应，但不成为事实权威、现实关系替代或需要用户照顾的主体。

工作区包含 Flutter 用户端（`apps/companion_client`）、七个 Go 服务（`services/`，含合成服务 `tts`）与共享契约（`packages/contracts`）。用户端与服务不直接共享代码，只共享合同。

## 当前阶段

进度与阶段口径以 `docs/acceptance/`（验收报告）与 `docs/handover/`（阶段交接）为准，本文不复述阶段清单；服务、契约与迁移的现状以仓库为准。

行为约定（红线、模块边界、工作方式）见 `CLAUDE.md`。

## 目录结构

```
football-companion/
├─ CLAUDE.md                    AI 协作行为约定（红线、任务契约、命令）
├─ CONTEXT.md                   领域术语与统一语言
├─ README.md
├─ .env.example                 变量分类模板（只有占位值）
├─ .gitignore
├─ go.work                      Go 工作区（S2 填充）
├─ apps/
│  └─ companion_client/         Flutter 用户端（多端壳，协议与无障碍优先）
├─ services/                    八个服务，各自独立模块边界
│  ├─ gateway/                  会话、权限与外部入口
│  ├─ facts/                    比赛事实、来源、确认与更正
│  ├─ companion/                对话编排、许可检查、降级
│  ├─ realtime/                 实时连接、打断与转发
│  ├─ privacy/                  删除、撤回屏障与数据生命周期
│  ├─ director/                 舞台与呈现状态（不含业务规则）
│  ├─ voice/                    语音回合、分段接收与桩转写
│  └─ tts/                      语音合成与内存音频
├─ packages/
│  ├─ contracts/                OpenAPI、事件清单、领域词汇（共享边界）
│  ├─ prompts/                  可审议提示词与审阅清单
│  ├─ evaluation/               黄金集、判定器、运行器、基线、报告
│  ├─ ui-tokens/                设计令牌占位
│  └─ gokit/                    共享 Go 模块：config/health/buildinfo/logging/httpserver
├─ infrastructure/
│  ├─ compose/                  本地编排
│  ├─ database/migrations/      结构迁移
│  ├─ observability/            观测约定（OTel 仅预留接口）
│  └─ deployment/               部署描述（未实现）
├─ operations/                  运行手册、数据治理、内容治理
├─ research/                    研究协议、场景、决策账本
├─ scripts/                     PowerShell 7 验收与运行脚本
└─ docs/
   ├─ handover/                 环境交接记录
   └─ acceptance/               验收报告（脚本生成）
```

**七个必须保持分离的对象**：比赛事实 / 本场会话 / 用户偏好与关系许可 / 共同记录 / 风险与投诉 / 运营配置 / 研究材料。它们在目录、契约、变量、访问控制与评估材料中各有独立位置。

## 运行入口（完整命令）

前置：PowerShell 7.7+、Flutter 3.50+ / Dart、Go 1.27+、Docker Desktop 4.100+、16 GB 内存、30 GB 可用磁盘。**不需要任何外部密钥**——所有外部地址都是 `.invalid` 占位，服务在缺省时进入受控降级而非报错退出。

```powershell
# 1. 环境与红线
pwsh scripts/verify-env.ps1
pwsh scripts/check-defaults.ps1

# 2. 本地依赖（仅 PostgreSQL 与 Redis，只监听 127.0.0.1）
pwsh scripts/dev-up.ps1
docker compose -f infrastructure/compose/compose.yaml exec postgres pg_isready -U app

# 3. 数据库迁移（读登记表，已应用版本跳过）
docker compose --env-file .env.local -f infrastructure/compose/compose.yaml run --rm migrate

# 4. 构建与静态检查（工作区根不是 Go 模块，按模块逐个构建）
go build ./packages/gokit/... ./services/gateway/... ./services/facts/... ./services/companion/... ./services/realtime/... ./services/privacy/... ./services/director/... ./services/voice/... ./services/tts/...
go vet ./packages/gokit/... ./services/gateway/... ./services/facts/... ./services/companion/... ./services/realtime/... ./services/privacy/... ./services/director/... ./services/voice/... ./services/tts/...

# 5. 服务与契约
pwsh scripts/check-services.ps1
pwsh scripts/check-contracts.ps1

# 6. 用户端
cd apps/companion_client; flutter analyze
cd apps/companion_client; flutter build web

# 7. 阶段门禁：代号见脚本 ValidateSet（如 D1–D7、OC1–OC5、RT1–RT4、DB1–DB4）
pwsh scripts/acceptance.ps1 -Stage DB1 -ProductDocsRoot product/docs
```

说明：

- `check-services.ps1` 巡检全部八个服务（含 voice 8086 / tts 8087），逐个读取 `/healthz`、`/readyz` 与 `/version`。
- `acceptance.ps1` 不带 `-ProductDocsRoot`（或环境变量 `FOOTBALL_PRODUCT_DOCS`）时，词汇一致性检查判为"未配置"，阶段不放行。
- 门禁失败时停在该阶段，不要绕过或放宽检查。

## 不可突破的边界

1. 用户观察不写公共比赛事实；
2. 候选事实不得被表述为结论；
3. 结束、安静、仅文字、低动态、取消、删除、暂停优先于任何自动生成；
4. 不保存原始语音与环境音；
5. 不使用恋爱化、排他、内疚、依赖话术；
6. 共享设备不展示私人资料；
7. 删除先生效（撤回屏障）再清理；
8. `FEATURE_*` 全部默认关闭。

完整清单见 `CLAUDE.md` §2。

## 文档地图

| 想了解 | 去看 |
|---|---|
| 产品全貌 | `product/docs/0.卷首/00-产品全貌.md` |
| 工程总纲 | `product/docs/5.AI Coding工程实践/00-总体开发方案.md` |
| 环境与骨架 | `product/docs/5.AI Coding工程实践/44-环境搭建与项目骨架.md`（`-施工设计` 为落地版） |
| 持久化 | `product/docs/5.AI Coding工程实践/56-PostgreSQL持久化、迁移与数据生命周期.md` |
| 评测 | `product/docs/5.AI Coding工程实践/57-Evals评测、黄金集与自动回归.md` |
| 术语 | `CONTEXT.md` |

## 首轮非目标

真实赛事数据源与真实模型供应商接入、身份提供方选型、计费、生产网络拓扑与正式发布审批；跨场记忆、赛后通知、主动发言的默认开启（相关 `FEATURE_*` 默认 `false`，开启属于产品决策）。

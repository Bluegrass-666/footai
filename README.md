# football-companion

面向成年足球观众的数字球友陪看服务——**单工作区、多应用与共享契约结构**（44 号 §4.1）。

用户可选择安静、文字、低动态或更热闹的本场体验；在需要时主动提问、查看已确认的比赛状态、管理自己明确保存的偏好与提醒，并随时自然结束。角色可以有稳定的足球审美和有限反应，但不成为事实权威、现实关系替代或需要用户照顾的主体。

工作区包含 Flutter 用户端（`apps/companion_client`）、七个 Go 服务（`services/`，含合成服务 `tts`）与共享契约（`packages/contracts`）。用户端与服务不直接共享代码，只共享合同。

## 当前阶段

**S0–S2：环境与骨架。** 本仓库目前只有目录结构、契约起点、配置基线、模块说明与治理文档，**没有任何业务实现**。

三个提交点的产物与验收见 `docs/acceptance/`；环境交接见 `docs/handover/`。

| 提交点 | 内容 | 状态 |
|---|---|---|
| S0 环境基线 | 目录骨架、`.env.example`、`.gitignore`、README、决策记录 | ✅ 通过（`s0-baseline`） |
| S1 本地依赖 | `compose.yaml`、`0001_init.sql`、启停与清理脚本 | ✅ 通过（`s1-local-deps`） |
| S2 契约起点 | 六服务壳 + gokit、三份契约、Flutter 最小页、三份提示词、评估骨架 | ✅ 通过（`s2-contracts`） |
| S3 用户控制（切片） | 模拟赛程与快照、访客会话、进入与本场结束（幂等） | ✅ 通过（`s3-user-control`） |
| S4 隐私边界（切片） | 删除本场数据、撤回屏障、删除后拒绝读写 | ✅ 通过（`s4-privacy`） |
| S5 评估工件（切片） | 确定性 runner、10 条 P0/P1 用例、基线覆盖门 | ✅ 通过（`s5-evals`） |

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
├─ services/                    七个服务，各自独立模块边界
│  ├─ gateway/                  会话、权限与外部入口
│  ├─ facts/                    比赛事实、来源、确认与更正
│  ├─ companion/                对话编排、许可检查、降级
│  ├─ realtime/                 实时连接、打断与转发
│  ├─ privacy/                  删除、撤回屏障与数据生命周期
│  └─ director/                 舞台与呈现状态（不含业务规则）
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

## 快速开始（S0–S2 完成后可用）

```powershell
# 1. 版本与环境
pwsh scripts/verify-env.ps1
pwsh scripts/check-defaults.ps1

# 2. 本地依赖（仅 PostgreSQL 与 Redis）
docker compose --env-file .env.local -f infrastructure/compose/compose.yaml up -d

# 3. 服务（工作区根不是模块，按模块构建）
go build ./packages/gokit/... ./services/gateway/... ./services/facts/... ./services/companion/... ./services/realtime/... ./services/privacy/... ./services/director/... ./services/voice/... ./services/tts/...
pwsh scripts/check-services.ps1

# 4. 用户端
cd apps/companion_client; flutter pub get; flutter run -d chrome --dart-define=APP_ENV=local
```

前置：PowerShell 7.7+、Flutter 3.50+ / Dart、Go 1.27+、Docker Desktop 4.100+、16 GB 内存、30 GB 可用磁盘。**不需要任何外部密钥**——所有外部地址都是 `.invalid` 占位，服务在缺省时进入受控降级而非报错退出。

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
| 产品全貌 | `../docs/0.卷首/00-产品全貌.md` |
| 工程总纲 | `../docs/5.AI Coding工程实践/00-总体开发方案.md` |
| 环境与骨架 | `../docs/5.AI Coding工程实践/44-环境搭建与项目骨架.md`（`-施工设计` 为落地版） |
| 持久化 | `../docs/5.AI Coding工程实践/56-PostgreSQL持久化、迁移与数据生命周期.md` |
| 评测 | `../docs/5.AI Coding工程实践/57-Evals评测、黄金集与自动回归.md` |
| 术语 | `CONTEXT.md` |

## 非目标（本阶段明确不做）

语音 / ASR / TTS / VAD / Live2D 渲染、跨场记忆、赛后通知、主动发言、真实赛事数据源、真实模型供应商、身份提供方选型、计费、导演台业务动作、完整页面细节。

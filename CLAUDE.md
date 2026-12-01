# CLAUDE.md

本文件是本仓库的工作约定，供 Claude Code 及其他 AI 协作工具阅读。产品背景见 `README.md`，领域术语见 `CONTEXT.md`。

**核心命题：本项目不是"做一个会聊天的角色"，而是做一项可被证明的用户承诺——比赛事实可解释、用户控制优先、资料可删除、能力可回退。** 任何便利都不能越过这条线。

## 1. 当前阶段

**S0–S5 与各能力阶段（D / I / F / E / VP / CP / DA / OC / SP / RT / DB）已交付；58–61 号尚未开始。**

已交付范围以 `docs/acceptance/` 与 `docs/handover/` 的记录为准，不以本文件的概述为准：

- 环境与骨架：S0–S5（环境基线、本地依赖、契约起点、用户控制、隐私删除、评测基线）；
- 服务与能力：D1–D7、I1–I5、F1–F5、E1、VP1–VP3、CP1–CP6d、DA1–DA3、OC1–OC5、SP1–SP3、RT1–RT4、DB1–DB4；
- 仓库现状：八个服务（`gateway/facts/companion/realtime/privacy/director/voice/tts`）、契约 1.19.0、迁移 `0001–0025`、门禁 `acceptance.ps1`。

**尚未开始**：58（安全、隐私、可观测与故障演练）、59（端到端验收与发布门禁）、60（灰度发布、回滚与生产运行）、61（版本复盘与下一阶段提案）。

以下仍属**首轮非目标**，不要去补，除非有对应的任务契约与决策记录：

- 真实赛事数据源与真实模型供应商接入
- 身份提供方选型、计费
- 生产网络拓扑与正式发布审批
- 跨场记忆、赛后通知、主动发言的默认开启——相关 `FEATURE_*` 默认 `false`，开启属于产品决策

阶段命名与完成口径仍在讨论中，见 `docs/handover/CLAUDE-阶段描述-问题卡.md`。

## 2. 红线（任何任务都不可越过）

1. **用户观察 ≠ 比赛事实。** 用户说"进了"只能作为本场输入，不得写入公共比分、`fact_revisions` 或任何事实域对象。
2. **候选不得被表述为结论。** 事实未确认时，角色、语音、动画、通知都不得给出确定语气。
3. **用户的结束、安静、仅文字、低动态、取消、删除、暂停，永远优先于自动生成。** 冲突时先停自动能力，再谈体验。
4. **不保存原始语音、环境音、长期行为痕迹。** 默认为零，而非"先存下再想办法删"。
5. **不使用恋爱化、排他、内疚、依赖话术**，不以孤独或连续使用索取留存。
6. **共享设备 / 投屏不得出现私人资料。** 恢复默认走访客最小模式。
7. **删除先生效再清理。** 撤回屏障（墓碑）建立后，写入、缓存、出站、迁移回填、备份恢复都必须被拒绝。
8. **`FEATURE_*` 全部默认 `false`。** 改变任一默认值属于产品决策，不是工程配置。
9. **任何示例、日志、提示词、提交物中不得出现真实密钥、真实用户内容、真实赛事账号。**

## 3. 工作方式：任务契约优先

改动任何模块前，先确认存在任务契约。缺失则先补齐，**不要猜测接口或跨边界改代码**。

任务契约必填项（`product/docs/5.AI Coding工程实践/00-总体开发方案.md` §4.3）：

```
任务名称 / 用户结果 / 为什么现在做 / 允许改动的模块 /
明确禁止触及的模块与资料 / 输入事实与不确定项 / 状态与合同变化 /
可访问与隐私要求 / 验收情境 / 失败·取消·回退条件 /
本地运行命令 / 交付物 / 停止条件
```

执行规则：

- **范围最小。** "允许改动的模块"要写窄；跨边界的改动先拆成合同先行子任务，再分别施工。
- **验收先行。** 先写用户可见场景（正常 / 取消 / 冲突 / 重连 / 删除 / 无障碍），再实现。
- **合同先合入。** 改变共享合同的变更先落 `packages/contracts`，消费者模块随后跟进。
- **交付回报：** 变更摘要、文件清单、命令结果、未解决风险、回退方法。不要用"已完成"代替证据。

## 4. 何时必须停下并提问

遇到下列情况，停止施工、保持相关能力关闭、提交一份问题卡（正在做什么 / 不确定什么 / 涉及哪些用户对象 / 已知风险 / 最少需要哪个决定 / 决定前的保守默认）：

- 不知道某条比赛信息是事实、观点还是候选
- 不知道某段用户内容能否跨场引用
- 不知道删除是否需要覆盖提醒、舞台、语音、人工或外部处理
- 不知道某能力是否已获得用户明确许可
- 需要新增用户数据类别、扩大保留、扩大外部发送
- 需要改变事实来源、确认规则或用户退出边界
- 任一质量门禁无法通过

**不要把"合理的工程改进"变成产品范围扩张。**

## 5. 技术栈与版本基线

| 层次 | 选型 | 版本基线 | 备注 |
|---|---|---|---|
| 实时服务 | Go | 1.27.x | 八个服务（gateway / facts / companion / realtime / privacy / director / voice / tts）+ `packages/gokit` |
| 关系型资料 | PostgreSQL | 16（容器） | 结构化事实、许可、状态版本、删除与审计 |
| 短时状态 | Redis | 7.4（容器） | 仅短生命周期会话 / 限流 / 广播，**不是事实来源** |
| 本地编排 | Docker Compose | v2 | 只监听 `127.0.0.1` |
| 接口契约 | OpenAPI 3.1 | — | 手写 + 文本级校验，S3 再引自动化链路 |
| 用户端 | Flutter + Dart | 3.50.x | `apps/companion_client`，多端壳，文字与控制优先 |
| 可观测 | `slog` JSON + request id | — | OTel 只预留接口 |
| 脚本 | PowerShell 7 | 7.7.x | 不用 make |

版本一经 `environment-baseline.txt` 冻结即不漂移；升级走新的决策记录。

## 6. 模块边界

| 路径 | 只负责 | 绝不放 |
|---|---|---|
| `apps/companion_client` | Flutter 用户端、无障碍状态、控制入口、平台适配 | 密钥、长期用户记录、人工投诉材料、公共事实写入 |
| `services/gateway` | 会话、权限、外部入口 | 事实规则、角色语义 |
| `services/facts` | 比赛事实、来源、确认、更正 | 用户观察、情绪、关系标签 |
| `services/companion` | 对话编排、许可检查、降级 | 隐形亲密度、未授权长期记忆 |
| `services/realtime` | 实时连接、打断、转发 | 业务判定、持久化事实 |
| `services/privacy` | 删除、撤回屏障、数据生命周期 | 角色表达、主动召回规则 |
| `services/director` | 舞台与呈现状态 | 业务规则、事实写入 |
| `services/voice` | 语音回合、分段接收、桩转写、取消清理 | 原始音频落盘、长期转写、角色表达 |
| `services/tts` | 定稿文字的语音合成、内存音频、单路租约 | 对话编排与门禁、播放状态、音频落盘 |
| `packages/contracts` | 状态、事件、接口合同（版本化） | 实现代码 |
| `packages/prompts` | 可审议提示词、规则卡、版本说明 | 真实用户内容 |
| `packages/evaluation` | 用例、判定器、基线、报告 | 可识别研究材料、真实语料 |
| `packages/gokit` | health / config / buildinfo / logging / httpserver | 任何业务逻辑 |
| `infrastructure` | 编排、迁移、观测、部署描述 | 生产密钥、外部账号 |
| `operations` | 运行手册、数据治理、内容治理 | 绕过用户许可的临时规则 |
| `research` | 协议、场景、决策记录 | 未经同意的正式用户数据 |

每个模块的 `README.md` 固定四段：**目的 / 合同 / 场景验收 / 运行入口**。缺任一段不接受提交。

## 7. 服务实现规范

- **端口固定**：gateway 8080、facts 8081、companion 8082、realtime 8083、privacy 8084、director 8085、voice 8086、tts 8087；绑定非回环地址必须显式配置并告警。
- **健康契约**（三个端点语义不可混用）：
  - `GET /healthz` → 进程活着，200，**不查依赖**
  - `GET /readyz` → 依赖就绪，200 / 503 并列出失败项，**不输出 DSN 或口令**
  - `GET /version` → 服务名、版本、commit、`contract_version`、`app_env`、`features`
- **日志**：JSON 行，字段 `ts, level, service, msg, request_id, route, status, duration_ms`；**不记录请求体、查询文本、语音片段**。
- **配置**：只读进程环境变量，不内置 dotenv；缺失或非法即拒绝启动（退出码 2）；`FEATURE_*` 未设置视为 `false`，非布尔值拒绝启动。
- **失败默认降级**：依赖不可达时保留文字与状态路径，不得返回陈旧数据或假装能力可用。
- **优雅退出**：SIGINT / SIGTERM 后 5 秒内退出。

## 8. 数据规范

- **六个持久化域分离**：比赛事实域 / 身份与会话域 / 用户资料域 / 陪看运行域 / 运营责任域 / 隐私与恢复域。跨域查询需要显式合同，不得为"少一次查询"拼接。
- **保留等级** R0 即时 / R1 本场 / R2 用户选择 / R3 事实治理 / R4 受限责任 / R5 恢复材料。新表必须能回答：属于哪一级、谁拥有、何时失效。
- **事务边界按用户后果划分**：删除请求的第一事务必须**先写墓碑**，再异步清理。
- **迁移四阶段**：扩展 → 双读写 → 回填核验 → 收紧。禁止在生产上做不可逆的大范围重写；历史记录缺许可或删除状态时视为不可安全转换，而不是补默认值。
- **备份恢复不绕过删除**：恢复后必须重放当前墓碑集合，再放行读取。
- 索引只服务明确查询路径；不为"未来也许能分析"建长寿命组合索引。

## 9. 评测规范

- **三层**：离线确定性 → 集成 → 端到端。硬门失败即阻断，不"再跑一次直到变绿"。
- **判定分工**：事实、时序、控制、资料、文本禁区由**确定性断言**裁决；连贯性、是否暗含压力等语义问题用模型判定或人工复核，**语义结果不能覆盖硬门**。
- **P0 不可豁免**：剧透、删除回写、结束后继续输出、越权资料——修复或关闭能力。P1 只允许有负责人、到期日、缩小范围的临时豁免。
- 用例只保存**合成、去识别**材料；每个用例必须有来源风险编号和退役条件。
- 高影响能力：**先写场景，再实现功能**。

## 10. 命令

以下命令已可用；任一门禁失败时停在该阶段，不要绕过或放宽检查。

注意：`check-services.ps1` 目前只覆盖六个服务；voice（8086）与 tts（8087）需单独构建并手工验证健康端点。`acceptance.ps1` 不带 `-ProductDocsRoot`（或环境变量 `FOOTBALL_PRODUCT_DOCS`）时，词汇一致性检查判为"未配置"，阶段不放行。

```powershell
# S0 环境验收
pwsh scripts/verify-env.ps1
pwsh scripts/check-defaults.ps1

# S1 本地依赖
docker compose --env-file .env.local -f infrastructure/compose/compose.yaml up -d
docker compose -f infrastructure/compose/compose.yaml exec postgres pg_isready -U app

# S2 服务与契约
# 注意：工作区根不是 Go 模块，`go build ./...` 在根目录会失败，按模块逐个构建
go build ./packages/gokit/... ./services/gateway/... ./services/facts/... ./services/companion/... ./services/realtime/... ./services/privacy/... ./services/director/... ./services/voice/... ./services/tts/...
go vet ./packages/gokit/... ./services/gateway/... ./services/facts/... ./services/companion/... ./services/realtime/... ./services/privacy/... ./services/director/... ./services/voice/... ./services/tts/...
pwsh scripts/check-services.ps1
pwsh scripts/check-contracts.ps1

# S2 用户端
cd apps/companion_client; flutter analyze
cd apps/companion_client; flutter build web

# 汇总门禁：每个阶段一条，阶段代号见脚本 ValidateSet（如 D1–D7、OC1–OC5、RT1–RT4、DB1–DB4）
pwsh scripts/acceptance.ps1 -Stage DB1 -ProductDocsRoot product/docs
```

## 11. 提交与审阅

- 一次提交只表达一个可审阅意图；标题 = 动作 + 用户结果，例如「让本场安静立即停止自动声音」。
- 禁用「杂项优化」「AI 改了一堆」这类说明。
- 分支类型：规格 / 合同 / 用户端 / 服务 / 修复 / 发布。不要在一个分支里叠加多类未完成变更。
- 审阅顺序：用户结果 → 是否扩大事实·资料·权限范围 → 结束·安静·取消·删除是否仍优先 → 合同兼容性 → 证据 → 可回退性。
- **模型输出是候选变更，不是证据。** 证据来自可重复运行的场景结果和人对边界的判断。

## 12. 文档索引

| 需要了解 | 去哪里 |
|---|---|
| 产品全貌与边界 | `product/docs/0.卷首/00-产品全貌.md` |
| 工程执行总纲 | `product/docs/5.AI Coding工程实践/00-总体开发方案.md` |
| 环境与骨架 | `product/docs/5.AI Coding工程实践/44-环境搭建与项目骨架.md`（含 `-施工设计` 落地版） |
| 持久化与生命周期 | `product/docs/5.AI Coding工程实践/56-PostgreSQL持久化、迁移与数据生命周期.md` |
| 评测与回归 | `product/docs/5.AI Coding工程实践/57-Evals评测、黄金集与自动回归.md` |
| 术语统一语言 | `CONTEXT.md` 与 `product/docs/8.附录/附录A-领域术语与统一语言.md` |
| 领域数据模型 | `product/docs/4.产品设计/41-领域数据模型设计.md` |
| API 与实时协议 | `product/docs/4.产品设计/42-API与实时协议设计.md` |

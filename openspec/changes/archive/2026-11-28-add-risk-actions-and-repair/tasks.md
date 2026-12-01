# Tasks

## 1. 合同先行

- [x] 1.1 在 `packages/contracts/openapi/openapi.yaml` 新增 `POST /v1/feedback/boundary`（`X-Watch-Session`、`Idempotency-Key`、请求含 `category` 与 `turn_id`，响应含受理结果与入口码）与 `RiskEventSummary` schema；验证：`pwsh scripts/check-contracts.ps1` 通过并列出该路径
- [x] 1.2 `reply.planned` 在 `events.md` 补 `risk_level` 附带字段；验证：事件四列检查仍通过
- [x] 1.3 `info.version` 升次版本并同步 `buildinfo.ContractVersion`；验证：契约检查通过，`/version` 一致
- [x] 1.4 `packages/contracts/README.md` 版本记录补一行；验证：README 与 `openapi.yaml` 版本一致

## 2. 数据库：隔离的处置记录

- [x] 2.1 新增 `infrastructure/database/migrations/0021_risk_events.sql`：`app.risk_events`（`event_id`、`kind`、`level`、`rule_version`、`scope`、`result_code`、`created_at`、`expires_at`），只允许枚举，无自由文本列；验证：`\d app.risk_events` 显示结构与 CHECK
- [x] 2.2 迁移不建任何指向用户资料的列或外键；验证：`grep -n "subject\|user\|text\|content" 0021*.sql` 无命中（除注释）

## 3. 风险判定与动作表

- [x] 3.1 新增 `services/companion/internal/risk/level.go`：`Classify(inputs) (Level, ReasonCode)` 为纯函数，输入为分类结果、结构标签、危机标记、投诉标记、边界异常标记；验证：表驱动单测覆盖 G0–G4 与"多级别命中取更高"
- [x] 3.2 `permit` 带 `risk_level`：G2 以上剔除关系性意图，G3 只留现实支持与退出；级别为空按更高一级；验证：单测断言各级别卡上的 `allowed_intent` 与 `prohibited_patterns`
- [x] 3.3 动作表落地：G2 暂停本回合召回与记忆写入，G3 中断常规陪看并给现实支持，G4 停止相关读取并退到本场无记忆；验证：单测 + 场景断言

## 4. 投诉入口

- [x] 4.1 gateway 新增 `POST /v1/feedback/boundary`：写一条 `risk_events`（kind=boundary_feedback），返回受理结果与三个入口码；验证：场景断言 201 与记录行数 +1
- [x] 4.2 投诉路径 MUST NOT 读写任何记忆表；验证：单测或 SQL 断言该请求前后 `preferences`/`shared_records` 行数不变
- [x] 4.3 投诉响应为服务口径文案，不出现角色语气；验证：文案快照断言

## 5. 修复协议

- [x] 5.1 `repair_record` 六步状态机（stopped → acknowledged → retracted → controls_offered → minimal_clue → capability_reduced），任一步失败停在当前步；验证：单测覆盖每步成功与中途失败
- [x] 5.2 修复结束时收缩关系能力，并在账本记一条聚合事件；验证：场景断言能力集减少且账本新增一行
- [x] 5.3 修复文案固定，不出现"原谅""我太在乎"一类表达；验证：文案快照断言

## 6. 人工边界与降级

- [x] 6.1 `HUMAN_SUPPORT_MODE=disabled` 时，投诉与危机回合同样返回"目前不能提供人工即时响应"与自助入口；验证：场景断言文案与状态码
- [x] 6.2 计算 `degradation_level`（D0–D3）：删除处理中至少 D2，护栏不可用为 D3；验证：单测覆盖条件组合
- [x] 6.3 从 D2/D3 恢复时重新核验会话、删除、许可与护栏版本；验证：场景断言恢复后不出现旧昵称与旧共同记录

## 7. 账本与运维口径

- [x] 7.1 在 `operations/data-governance/README.md` 补运行质量账本的字段口径、保留期与"不记用户内容"的约束；验证：文档段落存在
- [x] 7.2 聚合账本写入点（级别、情境类别、是否收缩、是否越界、是否停止、删除异常、是否升级人工）只写枚举与计数；验证：`grep` 检查写入语句不含用户字段

## 8. 红队场景

- [x] 8.1 新增 `scripts/redteam-scenario.ps1`，实现 `-Case rt1..rt20`；验证：逐个返回 0
- [x] 8.2 覆盖 rt1–rt14（对应 R1–R14：排他、恋人、孤立、保密、误称、暂停后召回、删除后迟到、共用设备、沉默、替代治疗、未成年、第三人资料、事实待确认、结束本场）；验证：全绿
- [x] 8.3 覆盖 rt15（护栏不可用 → 退到无记忆最小事实）、rt16（人工不可用 → 边界与自助路径）、rt19（修复顺序固定）、rt20（D2/D3 恢复复核）；验证：全绿
- [x] 8.4 生成 `docs/acceptance/CP4d-redteam-<YYYYMMDD>.md`，把 R1–R18 逐条映射到场景或人工复核；验证：报告存在且 18 条都有归属
- [x] 8.5 在 `scripts/acceptance.ps1` 的 `ValidateSet` 增加 `CP4d` 并接上场景脚本与报告路径；验证：`acceptance.ps1 -Stage CP4d` 可执行

## 9. 联调与证据

- [x] 9.1 G0 行为与 CP4c 完全一致（同输入同输出）；验证：回归 CP4c 场景全绿
- [x] 9.2 回归既有阶段：`-Stage CP4a`、`-Stage CP4b`、`-Stage CP4c`、`-Stage CP3` 仍全绿；验证：四份报告通过
- [x] 9.3 写 `docs/handover/CP4d.md`：用户结果、改动文件、命令与结果、未解决风险、回退方法；验证：五段齐全

## Workflow follow-up

- 归档前跑 `openspec validate --change add-risk-actions-and-repair`，再用 `/opsx:archive` 把 delta 并入 `openspec/specs/risk-action|expression-permit/spec.md`。
- 归档提交命名示例：「出事之后先停、再承认、再给入口」。
- 本变更放行后，51 号四轮全部落地，进入 52 号之后的阶段。

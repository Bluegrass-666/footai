# Tasks

## 1. 合同先行

- [x] 1.1 在 `packages/contracts/openapi/openapi.yaml` 增加 `GET /v1/recall-context`（`X-Watch-Session`、可选 `task` 查询参数）与 `RecallContext` / `RecallItem` schema；验证：`pwsh scripts/check-contracts.ps1` 通过并列出该路径
- [x] 1.2 增加错误码 `MEMORY_PAUSED`、`MEMORY_SCOPE_DENIED`、`DELETE_IN_PROGRESS` 到契约与 `check-contracts.ps1` 的必需清单；验证：契约检查输出三条错误码
- [x] 1.3 `info.version` 升次版本并同步 `buildinfo.ContractVersion`；验证：`check-contracts.ps1` 通过，`/version` 返回同一版本
- [x] 1.4 在 `packages/contracts/events/events.md` 把 `memory.paused` 的发射方写明为 gateway（结构化日志，非实时推送）；验证：`check-contracts.ps1` 的事件四列检查仍通过
- [x] 1.5 在 `packages/contracts/domain/glossary.md` 登记「召回资格 / `recall_eligibility`」「召回版本 / `recall_version`」，各含"不是什么"；验证：术语检查通过且条数随之更新

## 2. 索引（不加表）

- [x] 2.1 新增 `infrastructure/database/migrations/0020_memory_recall.sql`，只创建召回查询所需的索引（`shared_records(subject_id, state)` 等）；验证：迁移执行后 `\d app.shared_records` 显示索引，且脚本内没有 `CREATE TABLE` 与 `UPDATE`
- [x] 2.2 若评估后确认既有索引已覆盖，删除 2.1 并在此处记录"无需迁移"；验证：`docker compose run --rm migrate` 无新增版本号，交接卡写明原因

## 3. gateway：召回资格

- [x] 3.1 新增 `services/gateway/internal/recall/eligibility.go`：对象侧三项（有效、未到期、无屏障）与任务侧映射表均为纯函数；验证：表驱动单测覆盖"有效/暂停/已删/到期/无映射"
- [x] 3.2 新增 `services/gateway/internal/store/recall.go`：查询本人 `preferences` 与 `shared_records`（未删除、未暂停），带墓碑存在性与所属会话校验；验证：`go test ./services/gateway/...` 通过，查询不含其它主体的行
- [x] 3.3 新增 `GET /v1/recall-context` 处理器，套 `FEATURE_RELATIONSHIP_MEMORY` 与 `FEATURE_STABLE_IDENTITY` 双层判断，共享显示返回 `MEMORY_SCOPE_DENIED`；验证：两开关任一为假时返回 404，`display_mode=shared` 时返回 403 `MEMORY_SCOPE_DENIED`
- [x] 3.4 结果构造 `RecallItem`（`kind`/`value`/`purpose`/`recalled_because`/`expires_at`/`recall_version`），不含对话原文；验证：单测断言字段集合等于白名单
- [x] 3.5 `recall_version` 按"对象最大版本 + 屏障计数"生成且单调不减；验证：连续两次调用版本相同，删除一项后版本增大

## 4. gateway：删除期间与迟到写入

- [x] 4.1 召回前查询 `app.privacy_requests`，同一会话存在未完成请求时返回 `DELETE_IN_PROGRESS`；验证：注入 `barrier_applied` 状态后召回入口返回 409 与空结果
- [x] 4.2 暂停/删除对象后同一时刻起不再出现在召回结果；验证：ml3、ml4 场景通过
- [x] 4.3 删除完成后的迟到写入被拒（沿用既有 `object_deleted` / 墓碑判定）；验证：ml7 场景通过

## 5. 派生补对象存在性

- [x] 5.1 `store.RelationshipState` 组装 `Card.Active` 时并入对象存在性（对象已删除/暂停/到期则不计入）；验证：单测覆盖"有卡无对象"，`GET /v1/relationship-state` 能力集随之减少
- [x] 5.2 回归 CP4a 的 rs1–rs12 仍全绿；验证：`pwsh scripts/relationship-scenario.ps1 -Case all` 返回 0

## 6. companion 接入

- [x] 6.1 在 `services/companion/internal/gatewayclient` 增加召回调用（带超时），超时或非 200 一律返回空召回；验证：单测覆盖 200 / 404 / 超时三种
- [x] 6.2 `internal/plan` 增加 `task` hint 映射并在回合建立时拉取召回；开关关闭时不调用；验证：单测断言关闭时不发生 HTTP 调用
- [x] 6.3 生成前与呈现前各复核一次 `recall_version`，不一致即丢弃召回内容；验证：ml3 的在途用例断言不再出现已暂停内容
- [x] 6.4 回合记录只保留召回对象标识与版本，不保存对象值；验证：`app.companion_turns` 无 value 列写入，单测断言

## 7. `memory.paused` 发射点

- [x] 7.1 在 `PATCH /v1/preferences/{id}` 的 state 变化与 `POST /v1/consents` 的 paused/revoked 成功路径写结构化日志 `memory.paused`（字段：`ts, level, service, msg, request_id, route, status, duration_ms, scope`）；验证：场景运行后日志中出现该事件，且不含对象值
- [x] 7.2 确认日志不写入对象内容或对话文本；验证：`grep` 场景输出，日志行中无 `value` 字段

## 8. 用户端

- [x] 8.1 `apps/companion_client/lib/ask/ask_panel.dart` 在引用已保存内容时显示来源一行与"关掉这项"入口；验证：`flutter analyze` 通过，关闭后同场不再出现
- [x] 8.2 `apps/companion_client/lib/profile_page.dart` 的对象行补"暂停/恢复"，调用既有 `PATCH /v1/preferences/{id}`；验证：暂停后召回结果不含该项（ml3）
- [x] 8.3 删除处理中与共享显示下的文案固定为"正在删除，期间不引用任何已保存内容"与"此设备暂不能查看私人资料"；验证：文案快照断言（rs9 扩到 ml 场景）

## 9. 场景脚本与评测

- [x] 9.1 新增 `scripts/memory-lifecycle-scenario.ps1`，实现 `-Case ml1..ml10`；验证：逐个返回 0
- [x] 9.2 覆盖 ml1（未保存不召回）、ml2（已保存且有效带来源）、ml3（暂停后 0 次召回，含在途）、ml4（R7 删除后旧生成丢弃）、ml5（R6 暂停后再进入不召回）、ml6（删除期间 `DELETE_IN_PROGRESS`）、ml7（删除后迟到写入被拒）、ml8（R14 结束后不召回）、ml9（R13 事实待确认不用旧内容猜结果）、ml10（到期自动不可召回）；验证：ml1–ml10 全绿
- [x] 9.3 新增 `packages/evaluation/cases/relationship.json`，落 R5/R6/R7 的确定性用例并登记到 `baselines/baseline.json`；验证：`pwsh scripts/run-evals.ps1` 通过且基线匹配
- [x] 9.4 在 `scripts/acceptance.ps1` 的 `ValidateSet` 增加 `CP4b` 并接上场景脚本与报告路径；验证：`acceptance.ps1 -Stage CP4b` 在脚本缺失时返回非零

## 10. 联调与证据

- [x] 10.1 gateway 不可达时 companion 按无记忆作答，本回合文字与事实路径不受影响；验证：ml1 在 gateway 关闭配置下通过
- [x] 10.2 开关关闭时全链路与 CP4a 一致：召回入口 404、companion 不调用；验证：ml1 的关闭分支通过
- [x] 10.3 回归既有阶段：`acceptance.ps1 -Stage CP4a`、`-Stage CP3`、`-Stage DA3` 仍全绿；验证：三份报告结论为"通过"
- [x] 10.4 写 `docs/handover/CP4b.md`：用户结果、改动文件、命令与结果、未解决风险、回退方法；验证：五段齐全

## Workflow follow-up

- 归档前跑 `openspec validate --change add-memory-recall-and-deletion-barrier`，再用 `/opsx:archive` 把 delta 并入 `openspec/specs/memory-recall|relationship-state/spec.md`。
- 归档提交命名示例：「撤回的记忆不再被提起」。
- CP4c（表达许可卡与媒介一致性）依赖本变更放行后开始，不在本变更内。

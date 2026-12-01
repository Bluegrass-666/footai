# Tasks

## 1. 合同先行

- [x] 1.1 在 `packages/contracts/openapi/openapi.yaml` 增加 `GET /v1/consents`、`POST /v1/consents`、`POST /v1/consents/reset`、`GET /v1/relationship-state` 四条路径，声明 `X-Watch-Session`、`Idempotency-Key`、`expected_version` 与请求/响应 schema；验证：`pwsh scripts/check-contracts.ps1` 通过且能列出四条新路径
- [x] 1.2 增加错误码 `CONSENT_REQUIRED`、`CONSENT_EXPIRED`、`RELATIONSHIP_GUARDRAIL` 到契约与 `check-contracts.ps1` 的必需清单；验证：契约检查输出三条错误码
- [x] 1.3 将 `info.version` 由 `1.8.0` 升次版本，并同步 `packages/gokit/buildinfo/buildinfo.go` 的 `ContractVersion`；验证：`check-contracts.ps1` 通过，服务 `/version` 返回同一版本
- [x] 1.4 在 `packages/contracts/domain/glossary.md` 登记「关系状态 / `relationship_state`」「许可卡 / `consent_card`」「记忆对象 / `memory_object`」，每条含所属域、契约含义与"不是什么"；验证：`check-contracts.ps1` 的术语检查通过
- [x] 1.5 在 `packages/contracts/README.md` 记录本次契约增量的兼容性说明（新增路径，向后兼容）；验证：README 段落存在且与 `openapi.yaml` 版本一致

## 2. 术语 L3 复核

- [x] 2.1 在 `CONTEXT.md` 把「关系阶段 / Relationship Stage」标为已废止别名，主名改为「关系状态 / `relationship_state`」，并新增「记忆对象 / `memory_object`」条目；验证：三处词表检查（附录A / `CONTEXT.md` / `glossary.md`）对新增与废止术语均可解析
- [x] 2.2 在 `research/decisions/` 新增一条决策记录，写明：为什么状态不落库、为什么不建「长期默契」、术语废止对用户控制与资料范围的影响、回退方式；验证：`domain-glossary` 要求的决策文件存在且含影响说明段
- [x] 2.3 把 L3 待复核项写到交接卡的"未解决风险"并注明复核人；验证：`docs/handover/CP4a.md` 中出现该条

## 3. 数据库扩展

- [x] 3.1 新增 `infrastructure/database/migrations/0019_relationship_consent.sql`：`authorization_grants` 加 `purpose_version`、`notice_version`；`preferences` 加 `team_id`、`explains_terms`、`expires_at`；验证：`docker compose ... exec postgres psql -c '\d app.preferences'` 显示新列
- [x] 3.2 迁移只做扩展（无 `UPDATE`、无默认值回填），既有行的 `expires_at` 保持 `NULL`；验证：迁移后对既有行执行 `SELECT count(*) FROM app.preferences WHERE expires_at IS NOT NULL` 返回 0，且迁移脚本内 grep 不到 `UPDATE`
- [x] 3.3 确认回滚路径：迁移列保留、不写回滚 DDL，靠开关关闭新表面；验证：`docs/handover/CP4a.md` 的回退段写明该方法

## 4. gateway：许可写入

- [x] 4.1 新增 `services/gateway/internal/store/consent.go`：许可卡的读写、`scope` 必填校验、`expected_version` 校验、`reset` 全量撤回；验证：`go test ./services/gateway/...` 覆盖"无 scope 被拒""旧版本 409""reset 后生效许可为空"三个用例
- [x] 4.2 复用既有 `idempotency_keys` 实现同一 `operation_id` 重放返回首次结果；验证：同键同体连续两次 POST 返回相同响应体，`authorization_grants` 行数不变
- [x] 4.3 在 `services/gateway/cmd/gateway` 注册三条许可路径，并套 `FEATURE_RELATIONSHIP_MEMORY` 与 `FEATURE_STABLE_IDENTITY` 两层判断；验证：两开关任一为假时四条新路径均返回 404

## 5. gateway：状态派生

- [x] 5.1 新增 `services/gateway/internal/relationship/derive.go`：纯函数 `deriveState(grants, memories) (state, capabilities)`，按 `shared_watching → calibrated → initial` 顺序判定；验证：表驱动单元测试覆盖"无许可""仅表达""表达+观赛""观赛到期"四种输入
- [x] 5.2 注册 `GET /v1/relationship-state`，响应只含 `state`、`active_capabilities`、`evaluated_at`，不含 id 与历史；验证：`go test` 断言响应 JSON 字段集合等于白名单
- [x] 5.3 校验全仓没有第二处计算能力集：`grep -r "active_capabilities" services/` 只命中派生包与 HTTP 层；验证：grep 结果与预期一致，写进交接卡
- [x] 5.4 若 `EXPIRES` 为 `NULL`，派生与响应都把该项标记为"需复核"而不是视为永久；验证：单元测试覆盖 `NULL` 输入的输出

## 6. 开关与门禁

- [x] 6.1 在 `.env.example` 新增 `FEATURE_RELATIONSHIP_MEMORY=false`；验证：`pwsh scripts/check-defaults.ps1` 通过且列九项
- [x] 6.2 更新 `scripts/check-defaults.ps1` 的登记集合与条目数断言；验证：把该开关改成 `true` 时脚本返回非零并输出 `FEATURE_DEFAULT`
- [x] 6.3 在 `scripts/acceptance.ps1` 的 `ValidateSet` 增加 `CP4a`，并接上场景脚本与报告路径 `docs/acceptance/CP4a-<YYYYMMDD>.md`；验证：`acceptance.ps1 -Stage CP4a` 在场景脚本缺失时返回非零并标记"未实现"

## 7. 用户端设置界面

- [x] 7.1 在 `apps/companion_client/lib/profile_page.dart` 增加逐项许可开关行：项目名 / 当前值 / 用途 / 到期 / 关闭；验证：`flutter analyze` 通过，界面上每项都能单独关闭
- [x] 7.2 关闭一项后立即刷新 `GET /v1/relationship-state` 的能力集，不再显示该项；验证：手动走查 + rs3 场景
- [x] 7.3 共享显示或共享可见性下不展示许可详情，并以后端拒绝为准；验证：`display_mode=shared` 时设置区无许可入口，直接请求返回 403
- [x] 7.4 加文案快照断言：界面文案中不得出现四个状态名与"升级""解锁""等级""亲密度"；验证：rs9 通过

## 8. 场景脚本与证据

- [x] 8.1 新增 `scripts/relationship-scenario.ps1`，实现 `-Case rs1..rs12`；验证：`-Case rs1` 到 `-Case rs12` 逐个返回 0
- [x] 8.2 覆盖 rs1（无许可写路径返回 `CONSENT_REQUIRED` 且本场可用）、rs2（保存一项后能力多一项）、rs3（撤回后少一项且下回合不用）、rs4（幂等重放）、rs5（旧版本 409）、rs6（R17 五场零保存仍为 initial）、rs7（R18 只认最新）、rs8（R8 共用设备新会话为 initial）、rs9（文案快照）、rs10（共享显示拒绝）、rs11（观赛偏好 → `shared_watching`）、rs12（撤回观赛 → 回到 `calibrated`）；验证：rs1–rs12 全绿
- [x] 8.3 跑 `pwsh scripts/acceptance.ps1 -Stage CP4a` 生成报告；验证：报告存在、结论为"通过"、列出执行命令与原始输出摘要
- [x] 8.4 写 `docs/handover/CP4a.md`：用户结果、改动文件、命令与结果、未解决风险（含 L3 术语复核）、回退方法；验证：五段齐全

## 9. 跨模块联调

- [x] 9.1 验证开关关闭时全链路可用：`FEATURE_RELATIONSHIP_MEMORY=false` 下本场问答、静音、结束、删除全部正常；验证：rs1 在关闭配置下通过，四条新路径返回 404
- [x] 9.2 验证与既有身份流程不冲突：访客请求保存许可得到 `403 identity_required`，本场不受影响；验证：rs1 的访客分支通过
- [x] 9.3 回归既有阶段：`acceptance.ps1 -Stage DA3` 与 `-Stage CP3` 仍全绿；验证：两份报告结论仍为"通过"

## Workflow follow-up

- 本变更归档前需跑 `openspec validate --change add-relationship-state-and-consent`，并用 `/opsx:archive` 把 delta 并入 `openspec/specs/relationship-state|safe-defaults|domain-glossary/spec.md`。
- 归档提交按仓库规范命名，例如「让关系能力回到用户明确许可上」。
- CP4b 的施工设计卡（记忆召回与删除屏障）依赖本变更放行后开始，不在本变更内。

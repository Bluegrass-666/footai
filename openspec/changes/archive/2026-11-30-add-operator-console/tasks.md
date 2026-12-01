# Tasks

## 1. OC1 合同与骨架

- [x] 1.1 新增 `infrastructure/database/migrations/0023_operator_console.sql`（四张运营表 + `fact_ledger_replacement_uk` 部分唯一索引），验证：空库初始化与 0022 已有库升级均成功，重复执行不报错
- [x] 1.2 实现运营名册加载器与校验（`OPERATOR_ROSTER_FILE`、角色白名单、时间格式、token 哈希、空名册），验证：`go test ./services/facts/...` 覆盖缺失/非法/合法三类，非法时进程退出码为 2
- [x] 1.3 OpenAPI 升至 1.17.0 并加入 `/v1/admin/operator/*` 七条路径与三个新错误码，验证：`pwsh scripts/check-contracts.ps1` 通过且契约版本与 `buildinfo.ContractVersion` 一致
- [x] 1.4 扩展 `scripts/acceptance.ps1` 支持 `-Stage OC1..OC5`，验证：`pwsh scripts/acceptance.ps1 -Stage OC1` 生成报告且当前仅含迁移/契约/名册检查
- [x] 1.5 提交 `operator-roster.example.json` 并把真实名册加入 `.gitignore`，验证：示例可被加载器接受，`git status` 不含真实名册
- [x] 1.6 更新 `services/facts/README.md` 的合同与运行入口两段（名册、运营模式、新路径），验证：README 四段齐全且命令可直接执行

## 2. OC2 授权与场次运营状态

- [x] 2.1 实现运营鉴权中间件（token、有效期、角色、场次范围、场次运营状态），验证：单元测试覆盖 `not_found`/`expired`/`not_authorized`/`out_of_scope` 四种拒绝且无业务写入
- [x] 2.2 实现 `operator_match_state` 存储与 `POST /v1/admin/operator/match-state`，验证：并发两次转换只有一个成功，`expected_version` 不符返回 409
- [x] 2.3 新增 `scripts/operator-match.ps1` 并编写 `scenario-ops-after-collect.ps1`，验证：场次收束后发布路径返回 `match_collected`
- [x] 2.4 管理端点鉴权收口：名册存在时拒绝 `X-Admin-Token`，未配置名册时保持 47 行为，验证：`scenario-ops-unauthorized.ps1` 与 `scenario-score-conflict.ps1` 同时通过
- [x] 2.5 拒绝审计：token 匹配但角色/范围/状态不满足时写 `result='rejected'` 行，验证：场景结束后 `operator_audit` 中存在对应行且不含用户内容
- [x] 2.6 在 `operations/` 运行手册补充名册发放、失效与运营模式切换步骤，验证：按手册操作可完成一次模式切换与回退

## 3. OC3 草稿与复核

- [x] 3.1 实现 `operator_drafts` 存储与创建/提交/放弃动作（必须引用候选条目，`(match_id, client_draft_id)` 唯一），验证：单元测试覆盖无候选条目被拒与重复创建返回原草稿
- [x] 3.2 实现复核决定 `publish/wait/return/reject` 与五条发布门槛（含复核人 ≠ 创建人），验证：逐条门槛的单元测试各有一个反例
- [x] 3.3 发布落账：追加 `confirmed` 条目并触发既有投影，验证：`scenario-publish-confirmed.ps1` 得到 1:0/confirmed 且快照版本递增
- [x] 3.4 新增 `scripts/operator-draft.ps1` 与 `scripts/operator-decide.ps1`，验证：脚本回执区分已执行/已重复/已拒绝/需要复核
- [x] 3.5 编写 `scenario-draft-waiting.ps1` 与 `scenario-draft-no-event.ps1`，验证：等待中的草稿不改变快照且不产生 `fact.*` 事件
- [x] 3.6 更新 `services/facts/README.md` 与 OpenAPI 描述中的草稿/复核语义，验证：`check-contracts.ps1` 与 README 描述一致

## 4. OC4 幂等与并发

- [x] 4.1 实现 `operator_idempotency` 记录与 `Idempotency-Key` 处理（同键同摘要返回首次结果，同键不同摘要 409），验证：单元测试覆盖两类重复与窗口过期
- [x] 4.2 落实效果侧唯一约束与错误映射（草稿、发布、更正/撤回），验证：绕过键表直接重复执行仍只产生一条效果
- [x] 4.3 实现草稿 `revision` 与快照版本检查，验证：`scenario-stale-draft.ps1` 后提交者收到 `stale_revision`
- [x] 4.4 编写 `scenario-duplicate-publish.ps1`，验证：重复发布只产生一条事实版本与一次 `fact.confirmed`
- [x] 4.5 在 OpenAPI 与运行手册中写明幂等回执语义与 7 天窗口，验证：文档描述与 `scenario-duplicate-publish` 的实际响应一致

## 5. OC5 更正、撤回与审计

- [x] 5.1 实现 `facts/{id}/corrections` 与 `facts/{id}/retractions`，追加关联条目并复用回放，验证：同一目标第二条更正被拒，撤回与更正共存时撤回优先
- [x] 5.2 实现 `GET /v1/admin/operator/audit`（场次/对象/时间窗/理由），验证：返回最小字段且不含用户资料，越权角色被拒
- [x] 5.3 实现 `scripts/operator-retention.ps1`（默认 dry-run），验证：试运行只报告行数，`-Apply` 后草稿 30 天、审计 90 天、幂等 7 天数据被删除
- [x] 5.4 编写 `scenario-correction-invalidates.ps1`、`scenario-retraction-replay.ps1`、`scenario-audit-reconstruct.ps1`，验证：撤回后旧比分不复活，审计可重建一次更正的责任链
- [x] 5.5 更新 `docs/acceptance/OC5-<date>.md` 与 `docs/handover/OC5.md`，验证：报告中区分已运行、未运行与未证明项

## 6. 集成与放行

- [x] 6.1 回归 47 的既有场景（fixture 模式，不配置名册），验证：`scenario-goal-confirmation`、`scenario-score-conflict`、`scenario-goal-retraction`、`scenario-reconnect-after-correction` 全部通过
- [x] 6.2 名册模式全链冒烟：收束前发布、收束后拒绝、撤回收敛，验证：`pwsh scripts/acceptance.ps1 -Stage OC5` 汇总全部通过
- [x] 6.3 执行六条反向演练（草稿零事件、重复只一次、越权无副作用、收束阻断、撤回不复活、无模式 404），验证：每条均有命令输出作为证据
- [x] 6.4 更新 `CONTEXT.md` 与 `54-...-施工设计.md` 的偏差记录（如实现与本设计不一致），验证：偏差条目有对应负责人与后续切片

## Workflow follow-up

- 按项目审阅要求完成后归档该变更。
- 归档后核对 `openspec/specs/operator-console/spec.md` 的 Purpose 与新增需求是否完整迁入。

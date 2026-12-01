# CP4a 交接卡：关系许可与派生状态

> 阶段：CP4a（51 号施工设计 §5「CP4a 状态与许可」）
> 变更：`openspec/changes/add-relationship-state-and-consent/`
> 决策：`research/decisions/DEC-0007-relationship-permission-derived.md`
> 日期：2026-11-28

## 1. 用户结果

用户能逐项看见"允许我按什么方式说"（信息密度、声音方式、主队偏好、解释术语），并且：

- 每一项都能单独关掉；关掉后本场与以后都不再使用，也不影响继续看球；
- 没有允许任何一项时，保存对应偏好会被明确拒绝，不会静默落库，本场问答、静音、结束照常；
- 允许一项后，设置页立刻多出一项"当前生效"，不需要刷新页面；
- 页面上没有任何状态名、等级或成就式文案。

## 2. 改动文件

| 层 | 文件 | 说明 |
|---|---|---|
| 合同 | `packages/contracts/openapi/openapi.yaml` | 版本 1.9.0；新增 `/v1/consents`（GET/POST）、`/v1/consents/reset`、`/v1/relationship-state`；`Consent` / `ConsentCreate` / `ConsentList` / `RelationshipState` 四个 schema；`CONSENT_REQUIRED` / `CONSENT_EXPIRED` / `RELATIONSHIP_GUARDRAIL`；`feature_relationship_memory` |
| 合同 | `packages/contracts/domain/glossary.md` | 新增「关系状态 / `relationship_state`」「许可卡 / `consent_card`」「记忆对象 / `memory_object`」；共 45 条 |
| 合同 | `packages/contracts/README.md` | 版本记录表，1.9.0 向后兼容说明 |
| 合同 | `packages/gokit/buildinfo/buildinfo.go` | `ContractVersion` 1.7.0 → 1.9.0 |
| 术语 | `CONTEXT.md` | 「关系阶段」→「关系状态」；新增「许可卡」「记忆对象」 |
| 术语 | `product/docs/8.附录/附录A-领域术语与统一语言.md` | 同步三处一致 |
| 配置 | `packages/gokit/config/config.go`、`.env.example` | 第九个开关 `FEATURE_RELATIONSHIP_MEMORY=false` |
| 迁移 | `infrastructure/database/migrations/0019_relationship_consent.sql` | 只做扩展，见 §5 |
| 服务 | `services/gateway/internal/relationship/derive.go`(+`_test.go`) | 状态派生纯函数 |
| 服务 | `services/gateway/internal/store/consent.go`、`relationship.go` | 许可卡读写、全部撤回、生效判定、派生入口 |
| 服务 | `services/gateway/cmd/gateway/consent_handlers.go`(+`_test.go`) | 四条路由、`requireConsent` |
| 服务 | `services/gateway/cmd/gateway/main.go`、`profile_handlers.go` | 双层开关注册；保存偏好前核验许可；补 `ErrVersionConflict` → 409 |
| 用户端 | `apps/companion_client/lib/profile_page.dart` | 许可开关区、能力清单、需复核提示、`CONSENT_REQUIRED` / `CONSENT_EXPIRED` 文案 |
| 门禁 | `scripts/relationship-scenario.ps1`（新增）、`scripts/acceptance.ps1`、`scripts/check-contracts.ps1`、`scripts/check-defaults.ps1` | CP4a 阶段、rs1–rs12、契约与默认值断言、关系术语主名断言 |

## 3. 命令与结果

```powershell
go build ./packages/gokit/... ./services/gateway/... ...   # 通过
go vet  ./packages/gokit/... ./services/gateway/...        # 通过
go test ./services/gateway/...                             # 通过（relationship 与 cmd/gateway 有新增用例）
pwsh scripts/check-contracts.ps1                           # 通过 21 / 失败 0
pwsh scripts/check-defaults.ps1                            # 阻断 0（8 条历史 WARN，均为既有文档）
pwsh scripts/relationship-scenario.ps1 -Case all           # 通过 28 / 失败 0
pwsh scripts/acceptance.ps1 -Stage CP4a -ProductDocsRoot product/docs   # 通过 5 / 失败 0
pwsh scripts/acceptance.ps1 -Stage D3  -ProductDocsRoot product/docs    # 回归通过 5 / 失败 0
pwsh scripts/acceptance.ps1 -Stage CP3 -ProductDocsRoot product/docs    # 回归通过 4 / 失败 0
pwsh scripts/acceptance.ps1 -Stage DA3 -ProductDocsRoot product/docs    # 回归通过 4 / 失败 0
cd apps/companion_client; flutter analyze                  # No issues found
```

报告：`docs/acceptance/CP4a-20261128.md`、`docs/acceptance/D3-20261128.md`、`docs/acceptance/CP3-20261128.md`、`docs/acceptance/DA3-20261128.md`。

单一派生点核验：`grep -rn "active_capabilities" --include=*.go services/` 只命中 `services/gateway/internal/relationship/derive.go` 一处（JSON 标签），没有第二处计算能力集。

## 4. 未解决风险

1. **L3 术语复核已签署（2026-11-28）。** 「关系阶段」→「关系状态」、新增「记忆对象」属 L3 变更（`CONTEXT.md` 第 13 行）；复核人为**产品负责人本人**，结论记录在 `research/decisions/DEC-0007-relationship-permission-derived.md`。后续任何改变术语拥有者、删除范围或可见性档位的改动需重新按 L3 处理。
2. **`FEATURE_STABLE_IDENTITY` 仍是默认 `false`。** CP4a 的验收在显式置 `true` 的进程内完成，没有改默认值。默认值变更需要单独立卡（参照 `open-voice-gate`）。
3. **许可与资料的一致性只覆盖写入端。** 本轮在"保存偏好"前核验许可；`PATCH`（暂停/恢复）与后续读取不放行也不阻断。CP4b 的召回资格会接管读取端，届时需要把许可版本纳入召回核验。
4. **派生只用许可卡，不用对象存在性。** `51` 号施工设计 §D1 原写"观赛许可生效且对应记忆对象未到期"，实现按变更规格简化为"观赛许可生效"。CP4b 引入召回时要把对象存在性补进资格判定，否则可能出现"有卡无对象也算可用"。
5. **没有到期设置入口（已定：留到 CP4b）。** 界面会显示"还没有设置到期"，但本轮不提供选择器；`expires_at` 只能通过接口写入。到期选项集合（本场 / 赛季 / 长期）的实现与文案在 CP4b 与本轮之外单独确定。
6. **权限卡的状态列是本轮新增的扩展。** `authorization_grants.state` 未在 tasks 3.1 的字段清单里，为支持"可暂停"而加入；既有行保持 `NULL`（早于许可卡），不参与派生。

## 5. 迁移与回退

- `0019` 只加列与索引：`authorization_grants` 增 `purpose_version` / `notice_version` / `state`，`preferences` 增 `team_id` / `explains_terms` / `expires_at`；放宽 `preferences.kind` 的 CHECK 以接纳两类观赛偏好。
- 无 `UPDATE`、无业务默认值回填；既有行的 `expires_at` 与 `state` 保持 `NULL`（已验证 `count(*) where expires_at is not null = 0`）。
- **回退方法**：`FEATURE_RELATIONSHIP_MEMORY=false` 即关闭全部新表面（四条路由不注册，访问 404），既有身份与偏好路径不变；迁移列保留，不写回滚 DDL。

## 6. 下一阶段阻塞项

- CP4b（记忆召回与删除屏障）需要先解决 §4 的第 3、4 条，否则召回资格无从判定。
- CP4c（表达许可卡）要处理现存 `gate.go` 硬编码词表与"红线不是敏感词清单"的分歧，归属轮次已登记在 51 号施工设计 §2.3。

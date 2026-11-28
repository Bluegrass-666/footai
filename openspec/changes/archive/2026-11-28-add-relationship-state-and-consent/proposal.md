# Proposal

## Why

陪看服务目前已经能保存偏好与共同记录，但"保存"与"可以使用什么说法"之间没有任何一道显式的许可边界：`app.authorization_grants` 只写过一种 `preference.storage`，没有任何用户可见的许可表面，也没有任何地方能回答"此刻哪些表达被允许、为什么"。方案 `51-关系状态、记忆与人格护栏.md` 要求关系能力先有许可，才谈召回与表达。本篇先把许可与状态立起来，否则后续三轮（记忆召回、表达许可卡、风险动作）都无从判断可用性。

## What Changes

- 新增面向用户的**许可卡表面**：`GET /v1/consents`、`POST /v1/consents`、`POST /v1/consents/reset`。一张卡只对应一个对象、一个用途、一个范围、一个到期策略；无 `scope` 的批量写入 MUST 被拒绝。
- 新增**只读的关系状态派表面**：`GET /v1/relationship-state`，返回 `state`（`initial` / `calibrated` / `shared_watching`）与 `active_capabilities`。状态**不落库**，由生效许可与未到期记忆现算；响应不含 id、不含历史、不含任何分数字段。
- 状态集合为三态；**不建**「长期默契」。升级只能由一次明确的用户动作触发，场次数、连续时长、对话长度、沉默与情绪语言 MUST NOT 成为输入。
- 首轮许可类型为**表达偏好**与**观赛偏好**两类；为此扩展 `app.preferences`（队伍、术语解释、`expires_at`）与 `app.authorization_grants`（`purpose_version`、`notice_version`），新增迁移 `0019_relationship_consent.sql`。
- 新增单一能力开关 `FEATURE_RELATIONSHIP_MEMORY`，**默认 `false`**；关闭时许可与状态路由不注册，访问得到 `404`，本场文字与事实能力不受影响。
- 界面只显示当前生效的能力清单与关闭入口，**MUST NOT** 出现 `初始` / `已校准` / `共同观赛` / `长期默契` 任一状态名，也不得出现"升级""解锁""等级"类文案。
- **BREAKING（术语，L3 待复核）**：`CONTEXT.md` 的「关系阶段 / Relationship Stage」标为已废止别名，统一为「关系状态 / `relationship_state`」；新增词条「记忆对象 / `memory_object`」。依 `CONTEXT.md` 第 13 行，涉及关系与许可的语义变更为 L3，需产品与风险负责人复核，并在 `research/decisions/` 留下决策记录。
- 不新建服务（许可与状态挂 gateway 既有 profile 路由组），不新增 `memories` 表，不改任何既有 `FEATURE_*` 默认值。

## Capabilities

### New Capabilities

- `relationship-state`: 关系能力由用户明确许可派生而非累积；定义许可卡的对象、用途、范围、到期与撤回语义，许可不得通过沉默、使用频次或情绪表达获得；定义三态能力门槛及其合法降级；定义状态与能力对用户可见的边界（只显示能力，不显示状态名）。

### Modified Capabilities

- `safe-defaults`: 登记项由八项变为九项，且"默认关闭"的断言 MUST NOT 依赖写死的条目数；新增 `FEATURE_RELATIONSHIP_MEMORY` 必须显式登记且为 `false`。
- `domain-glossary`: 「关系阶段」MUST 仅作为「关系状态」的废弃别名出现，契约键 MUST 为 `relationship_state`；新增「记忆对象 / `memory_object`」登记要求。

## Impact

- **契约**：`packages/contracts/openapi/openapi.yaml`（三条许可路径、一条状态路径、删除版本与 `operation_id` 幂等、`CONSENT_REQUIRED` / `CONSENT_EXPIRED` / `RELATIONSHIP_GUARDRAIL` 错误码），`info.version` 由 `1.8.0` 升次版本；`packages/contracts/domain/glossary.md` 新增与废止术语。
- **服务**：`services/gateway`（`internal/store` 许可读写与状态派生、`cmd/gateway` 路由注册）；不新增服务，不改端口。
- **数据库**：新增迁移 `infrastructure/database/migrations/0019_relationship_consent.sql`（`authorization_grants` 补 `purpose_version` / `notice_version`；`preferences` 补队伍、术语解释、`expires_at`）。无删列、无数据改写。
- **用户端**：`apps/companion_client/lib/profile_page.dart` 与房间页设置区新增逐项许可开关与到期说明；共享显示下不展示许可详情。
- **配置**：`.env.example` 新增 `FEATURE_RELATIONSHIP_MEMORY=false`；`scripts/check-defaults.ps1` 的登记集合与 `scripts/acceptance.ps1` 的 `ValidateSet` 同步。
- **门禁与证据**：新增 `scripts/relationship-scenario.ps1 -Case rs1..rs12`；`acceptance.ps1 -Stage CP4a`；报告 `docs/acceptance/CP4a-<YYYYMMDD>.md`；交接 `docs/handover/CP4a.md`。
- **不影响**：事实账本、比赛快照、语音链路、播放资格、既有身份与注销流程的行为语义；`FEATURE_STABLE_IDENTITY` 默认值不变，本变更的验收在显式置 `true` 的验收配置下进行。

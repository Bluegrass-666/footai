# Design

## Context

见 `proposal.md` 的 Why。设计受以下现状约束：

- `app.authorization_grants`（`subject / action / object_type / object_id / scope / granted_at / expires_at / revoked_at / source`）结构已接近许可卡，但只写过一种 `action='preference.storage'`，且没有 HTTP 表面。
- `app.preferences` 已有 `info_density` / `sound_mode` / `low_motion_default` / `quiet_default`、`purpose`、`state=active/paused/deleted` 与版本，缺 `expires_at`、队伍与术语解释字段。
- 全部资料路由挂在 `FEATURE_STABLE_IDENTITY` 之后；默认 `false`，不得在本次变更中改动。
- 幂等已有 `app.idempotency_keys` 与 `409 idempotency_conflict` 语义；版本冲突已有 `409 version_conflict`。
- 契约单一来源：`packages/contracts/openapi/openapi.yaml`、`events/events.md`、`domain/glossary.md`；`info.version` 与 `/version` 的 `contract_version` 必须一致。
- 施工设计 `product/docs/5.AI Coding工程实践/51-关系状态、记忆与人格护栏-施工设计.md` 附录 A 已定四项：状态不落库、不建「长期默契」、观赛偏好进本轮、不新建服务。

## Goals / Non-Goals

**Goals:**

- 许可成为可授予、可暂停、可撤回、可幂等重放、可版本校验的一等对象。
- 关系状态成为**纯函数**产物：同样的许可与记忆集合，永远得到同一状态与能力集。
- 界面能回答"现在按什么方式说话、为什么、怎么关"，且回答里没有等级。

**Non-Goals:**

- 不做召回：本轮不读取任何记忆对象进入生成上下文（CP4b）。
- 不做表达许可卡：不改变 `services/companion` 的五道门（CP4c）。
- 不做风险动作表与修复协议（CP4d）。
- 不做账号级主体、跨设备合并、到期提醒与复核通知。

## Decisions

### D1 关系状态不落库，实时派生

状态由 `active_consents(scope)` 与未到期记忆集合计算，实现为 gateway 内一个纯函数 `deriveState(grants, memories) (state, capabilities)`。

- 备选：新增 `relationship_states` 表。否 —— 有主键与版本号就会有人加 `level` 与"升级"文案，且撤回与降级要维护第二条写路径，与"降级应由撤回自然发生"冲突。
- 代价：读取要聚合；由于本轮数据量是"单主体数十行"，聚合成本可忽略；派生逻辑必须只有一处，禁止在其他位置重复判断状态。

派生规则（三态，按此顺序判定，命中即停）：

| 状态 | 条件 | 能力集 |
|---|---|---|
| `shared_watching` | 至少一项观赛许可生效，且对应记忆对象未到期 | 表达类 + 观赛类 |
| `calibrated` | 至少一项表达许可生效 | 表达类 |
| `initial` | 其余 | 空 |

### D2 复用既有对象，不建 `memories` 表

许可卡写入 `app.authorization_grants`（`action` 扩展为 `expression.preference` / `match.preference`）；被许可的对象仍是 `app.preferences` 行。

- 备选：新建 `app.memories` 统一对象表并把 `preferences` 迁入。否 —— 会造出第二套"什么算用户资料"的真相源，删除屏障要同时覆盖两处（与 `privacy` 的墓碑语义冲突），且迁移属不可逆大范围重写。
- 备选：双轨（新表只装有到期的长期对象）。否 —— "哪些进新表"的判定本身会成为新的隐式规则。
- 代价：`preferences` 语义从"偏好"扩为"被许可的记忆对象"，需在 `glossary.md` 的「用户偏好」条目中写清它同时承载记忆对象。

### D3 不新建服务，在 gateway 内拆包

`/v1/consents`、`/v1/relationship-state` 与既有 `/v1/preferences`、`/v1/shared-records` 同组注册，共用同一个开关与 `X-Watch-Session` 约束；内部按 `consent`（写入与版本）与 `relationship`（派生）两个包拆分。

- 备选：新建 `services/relationship`（8088）。否 —— 删除屏障由 `privacy` 单一持有，拆服务会把"撤回是否已生效"变成跨服务事务，恰是本阶段最不能出错的路径。
- 代价：gateway 体积增长，后续 CP4b 要再进一次 gateway；用包边界控制，不让 `consent` 依赖 `factsclient` 或 HTTP 层。

### D4 许可写入语义

- 必填 `scope`；缺失即 `400 bad_request`，不做"默认全部"。- 必填 `Idempotency-Key`（与既有高影响写一致），同键同体重放返回首次结果。
- 携带 `expected_version` 时做版本校验，旧版本返回 `409 version_conflict`；不携带时按"新增或覆盖当前有效卡"处理，但仍生成新的 `purpose_version`。
- `POST /v1/consents/reset` 撤回全部许可并写一条墓碑语义的版本推进，等价于把状态压回 `initial`，不删除 `preferences` 行（删除仍走各自的 `DELETE`）。

**偏差（2026-11-28 施工中确定）**：本设计**不做**"许可与对象同一次事务写入"。许可卡与偏好是两次独立请求（用户先在设置里打开一项，之后才保存对应对象），跨请求没有共享事务；实现采用"先有卡才允许写对象"的校验（无卡 `CONSENT_REQUIRED`，到期 `CONSENT_EXPIRED`），意图由场景 rs1 / rs3 覆盖。若将来确实需要一次调用同时建卡与建对象，属于新的契约变更，不在本变更内。

### D5 迁移只做"扩展"

`0019_relationship_consent.sql` 只加列与约束：`authorization_grants.purpose_version`、`notice_version`；`preferences.team_id`、`explains_terms`、`expires_at`。不删列、不改既有行、不补默认值。

- 既有 `preferences` 行的 `expires_at` 保持 `NULL`。`NULL` 的语义是"用户未选择到期"，读取时按"需要复核"处理（能力仍可用，界面提示可设置到期），**不**回填任何默认期限——按"历史记录缺许可状态时不得补默认值"处理。
- 回滚：加列可保留（无需回滚 DDL），回滚靠 `FEATURE_RELATIONSHIP_MEMORY=false` 关闭路由。

### D6 开关与注册点

`FEATURE_RELATIONSHIP_MEMORY` 默认 `false`，在 gateway 的 profile 路由组内再套一层判断：为假时不注册三条许可路径与一条状态路径（访问得到 `404`），而不是注册后返回 403。与 `identity-profile` 的"身份路径默认关闭"同一手法。

### D7 界面只讲能力

设置页每行结构固定为：项目名 / 当前值 / 用途一句话 / 到期（或"长期"）/ 关闭开关。文案中禁止出现四个状态名与"升级""解锁""等级""亲密度"。该约束用文案快照断言（rs9）保证，而不是靠评审。

### D8 错误语义

| 场景 | 返回 | 用户可见 |
|---|---|---|
| 无对应许可而写入/读取受保护对象 | `403 CONSENT_REQUIRED` | 说明可选项与本场不受影响 |
| 许可已到期 | `409 CONSENT_EXPIRED` | "这项需要重新选择" |
| 旧版本写入 | `409 version_conflict` | 无提示，刷新后按最新 |
| 开关关闭 | `404` | 不展示入口 |
| 共享显示下读取私人许可 | `403 unauthorized_scope` | "此设备处于共享显示" |

## Risks / Trade-offs

- **状态派生出现第二处判断** → 派生写成单一纯函数并配表驱动单元测试；`code review` 检查其他包不得直接读 `authorization_grants` 计算能力。
- **`preferences` 语义被扩宽后旧读取方误当作普通偏好** → 在 `purpose` 上区分，并在交接卡登记所有读取方。
- **`expires_at IS NULL` 被当成永久有效** → 明确"未选择到期"与"长期"的区别：长期必须是用户显式选定，写入具体到期日（如 +365 天）并可见。
- **新开关被顺手打开** → `check-defaults.ps1` 登记九项，任一为 `true` 即失败。
- **迁移在有既有行的库上执行** → 只加列，且 `NOT NULL` 约束只加在可安全默认的空值上；不允许带默认值回填业务语义。
- **术语 L3 未复核就合入** → proposal 与 tasks 均标注 L3，`research/decisions/` 决策记录缺失时门禁失败（`domain-glossary` 既有要求）。

## Migration Plan

1. 合同先行：`openapi.yaml` 升次版本、`glossary.md` 加条目并废止旧名；`check-contracts.ps1` 通过。
2. 迁移 `0019` 上库（仅扩展）；既有数据不动。
3. 路由与派生函数上线，`FEATURE_RELATIONSHIP_MEMORY` 仍为 `false`（对外不可见）。
4. 用户端入口随开关一起出现；验收在显式置 `true` 的验收配置中执行。
5. 回滚：把开关置回 `false` 即关闭全部新表面；迁移列保留，不影响旧路径。

## Open Questions

- 到期选项集合（如"本场 / 本赛季 / 长期"）的具体文案与取值，由产品在实现时确定；不影响派生规则与合同字段（字段统一为 `expires_at`）。

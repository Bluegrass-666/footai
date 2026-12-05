# contracts — 状态、事件与接口合同

## 目的

在功能出现之前，先定义"可以说什么、不可以说什么"。这里是用户端、服务端与评测共享的唯一边界语言。

**不解决**：实现、渲染、存储细节。合同先合入，消费者模块随后跟进（`../5.AI Coding工程实践/00-总体开发方案.md` §9.2）。

## 合同

```
contracts/
├─ openapi/openapi.yaml     三个健康端点 + 本场会话、身份与资料、事实、语音、陪看、投递、合成、播放、许可与关系状态
├─ events/events.md         三十四个事件：含义 / 用户后果 / 附带状态 / 停止行为
└─ domain/glossary.md       契约级术语登记（59 条），完整词汇见 ../../CONTEXT.md
```

- **版本**：`info.version` 与 `contract_version` 同步；破坏性变更升主版本并写兼容策略。
- **禁止**：一个状态只存在于某位成员的说明里；只描述工程动作而没有用户后果的事件；"先留个通用字段"。

### 版本记录

| 版本 | 增量 | 兼容性 |
|---|---|---|
| 2.23.0 | 结束本场一定收束到终场：`finish` 在没有运行中回放时按脚本补完缺失事件，新增 422/503 响应 | 向后兼容：行为说明与错误码 |
| 2.22.0 | 结束本场收束到终场：新增 `POST /v1/admin/replays/{match_id}/finish` | 向后兼容：新增路径 |
| 2.21.0 | 结束本场停止回放：新增 `POST /v1/admin/replays/{match_id}/cancel`，gateway 在结束本场时调用 | 向后兼容：新增路径 |
| 2.20.0 | 终场预热：新增 `POST /v1/speech/warm`（只合成与缓存），音频缓存 TTL 可配置 | 向后兼容：新增路径 |
| 2.19.0 | 回放状态只读查询：`GET /v1/watch-sessions/{id}/replay` 与 `GET /v1/admin/replays/{match_id}` 返回 running / elapsed_minutes / speed / duration_minutes | 向后兼容：新增只读路径 |
| 2.18.0 | 回放启动响应增加 `speed` 与 `duration_minutes`（409 另带 `elapsed_minutes`），供客户端展示比赛时钟 | 向后兼容：新增可选字段 |
| 2.17.0 | 回放前重置本场：`REPLAY_RESET_BEFORE_START=true` 时先重置该场的冲突簇、账本与快照并写入 waiting，再开始播放；失败返回 `503 reset_failed`，不启动回放 | 向后兼容：行为说明与错误码，请求/响应不变 |
| 2.16.0 | 受控回放入口：会话级 `POST /v1/watch-sessions/{id}/replay` 与 facts 管理端点 `POST /v1/admin/replays`；开关 `REPLAY_ADMIN_ENABLED` 默认关闭，未开不注册；脚本按 `match_id` 白名单解析，管理令牌不下发客户端 | 向后兼容：只新增路径与可选字段 |
| 2.15.0 | 会话控制与会话视图增加可选 `supported_side`（我的主队，迁移 0035） | 向后兼容：只新增可选字段 |
| 2.14.0 | 舞台默认角色改为 `lixiaozhi`；兔子保留为可切换与备用角色（迁移 0034） | 向后兼容：字段与枚举不变，仅默认值 |
| 2.13.0 | 舞台配置增加角色清单 `characters` 与本场 `character_id`（角色切换，迁移 0033） | 向后兼容：只新增可选字段 |
| 2.12.0 | 新增 `period_event` 槽位与 `stage` 提醒类别：中场休息、补时阶段 | 向后兼容：只新增槽位、枚举与可选字段 |
| 2.11.0 | 进球事件详情增加 `assist`，进球提醒播报进球者与助攻者 | 向后兼容：只新增可选字段 |
| 2.10.0 | 主动提醒增加 `card`，紧凑模式覆盖每个新事件（UX-2） | 向后兼容：只新增枚举值 |
| 2.9.0 | 主动提醒增加 `substitution`；安静不再抑制文字提醒（UX-1） | 向后兼容：只新增枚举值 |
| 2.8.0 | 快照增加 `confirmed_event_count`（R-1 修正） | 向后兼容：只新增可选字段 |
| 2.7.0 | 主动提醒分类 `proactive_kinds`、快照 `recent_changes`、投递 `event_key`（PR-2） | 向后兼容：只新增可选字段与列表 |
| 2.6.0 | 主动提醒：会话授权 `allow_proactive`、只读状态端点、投递 `copy`（PR-1） | 向后兼容：只新增可选字段与只读端点 |
| 2.5.0 | 通用反馈与举报 `POST /v1/feedback`：只选类别、零文本、返回可执行结果（FB-1） | 向后兼容：只新增端点与枚举 |
| 2.4.0 | 赛后收束 `POST /v1/session-recaps`：两句已确认事实回顾，正文不落库（R-1） | 向后兼容：只新增只读-即弃端点 |
| 2.3.0 | 六类事实槽位：红黄牌、换人、裁判判罚；时间线 kind/detail 与快照 recent_events（F-EVENTS-1） | 向后兼容：只新增事件类型与可选字段 |
| 2.2.0 | 公开事件时间线 `GET /v1/matches/{id}/timeline`（F-REPLAY-1） | 向后兼容：只新增只读端点与 schema |
| 2.1.0 | 动作级限流：建会话、身份/恢复发起、观察、语音回合（W3） | 向后兼容：只新增 429 分支 |
| 2.0.0 | 会话控制与整场删除绑定 `X-Watch-Session`（W2-B/C） | **破坏性**：既有不带头的调用返回 400/404 |
| 1.20.0 | 身份确认与恢复的失败尝试限制：`429 too_many_attempts`（W2-A） | 向后兼容：只新增错误分支与响应头 |
| 1.19.0 | 实时票据：用户端用短期票据建立实时连接（RT） | 向后兼容：minor 变更 |
| 1.18.0 | 安全暂停合同：迁移 `0024` 与暂停/恢复路径（SP） | 向后兼容：minor 变更 |
| 1.17.0 | 导播台合同：迁移 `0023`，运营草稿、复核与发布（OC） | 向后兼容：minor 变更 |
| 1.16.0 | 素材缺失时降级为一行文字（不再假装完整呈现） | 向后兼容：minor 变更 |
| 1.15.0 | 晚到的投递动作不再补演；过期即取消 | 向后兼容：minor 变更 |
| 1.14.0 | 事实待确认时角色只等待，不做结论性表达 | 向后兼容：minor 变更 |
| 1.13.0 | 舞台可见性：角色是否出现在屏幕上由用户选择 | 向后兼容：minor 变更 |
| 1.12.0 | CP4d：`POST /v1/feedback/boundary`（边界反馈）、`BoundaryFeedbackResult` / `RiskEventSummary`、`reply.planned` 补 `risk_level` | 向后兼容：只新增路径、schema 与附带字段 |
| 1.11.0 | CP4c：`reply.planned` 补表达许可卡的 `allowed_intent` / `prohibited_patterns`；关系门按卡判定 | 向后兼容：只增附带字段，不新增路径与错误码 |
| 1.10.0 | CP4b：`GET /v1/recall-context`（召回上下文）、`RecallItem` / `RecallContext`、`MEMORY_PAUSED` / `MEMORY_SCOPE_DENIED` / `DELETE_IN_PROGRESS` | 向后兼容：只新增路径、schema 与错误码 |
| 1.9.0 | CP4a：许可卡（列出 / 创建 / 全部撤回）、只读关系状态、`CONSENT_REQUIRED` / `CONSENT_EXPIRED` / `RELATIONSHIP_GUARDRAIL`、开关 `FEATURE_RELATIONSHIP_MEMORY` | 向后兼容：只新增路径、错误码与开关；既有路径的请求与响应不变 |
| 1.8.0 | CP3a：语音合成与播放状态 | 向后兼容 |

## 场景验收

| 情境 | 期望 |
|---|---|
| 新增事件 | 契约评审六问可答：谁发起、谁可读、用户在哪看到、能否待确认、能否关闭/暂停/删除、失败回到哪 |
| 合同变更 | 有版本号、兼容策略、错误、回退说明 |
| 消费者落后 | 未知版本按保守方式退化，不猜测字段含义 |
| 校验 | `check-contracts.ps1` 通过：文件存在、九事件齐全、三段说明齐全、OpenAPI 三路径齐备 |

## 运行入口

```powershell
pwsh scripts/check-contracts.ps1
```

本阶段为文本级校验，不引入完整 OpenAPI 语法链（D5）。

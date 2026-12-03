# Design

## Context

- `POST /v1/feedback/boundary` 已存在：只接受边界类别，写 `risk_events`（类别、级别、规则版本、范围），响应含 `human_support` 与退出路径；客户端不可达。
- `checkIdem` 与 `rememberIdem` 已提供幂等；`HUMAN_SUPPORT_MODE` 控制人工可用文案。
- `risk_events` 没有自由文本列，也没有 turn 关联列；这正好支撑「零用户内容」。
- 客户端 `profile_page.dart` 是设置入口；本场页有控制面。

## Goals / Non-Goals

**Goals**

- 通用反馈/举报：类别选择、两步提交、可执行结果、幂等。
- 零自由文本、零身份、零新增数据类别。

**Non-Goals**

- 用户对用户举报、附件、SLA、自由文本、自动分类到事实域。

## Decisions

### D1. 新增通用端点，保留边界端点

`POST /v1/feedback` 接受 `kind=feedback|report` 与类别枚举；边界端点保留，职责更专一。备选「扩展 boundary 端点」被否：会混淆越界处置与普通反馈的规则版本与级别。

### D2. 类别到处置级别的确定性映射

- `fact_error`、`experience`、`other` → G1
- `expression`（表达不当）、`kind=report` → G2（需人工复核）
映射写在代码常量里，不调用模型。备选「全部 G1」被否：表达不当与举报需要更高复核优先级。

### D3. 不保存自由文本，也不保存 turn_id

请求只含 `kind` 与 `category`。不接收 `turn_id`：`risk_events` 无关联列，保存它会引入会话关联；用户拿 `event_id` 作为后续凭证。备选「保存 turn_id 便于定位」被否：违反最小化，且日志与处置记录不得含会话标识。

### D4. 幂等范围与会话

幂等范围用 `session_id + ":feedback"`（与 boundary 的 `:feedback` 区分，可用 `:feedback-general`）。同键同请求返回首次响应；同键不同请求 409。

### D5. 客户端两步入口

设置页新增「反馈与举报」卡片：点开对话框 → 选择类别 → 提交 → 结果说明（受理、事件编号、人工是否可用、退出路径按钮）。不提供自由输入框。失败显示「暂时无法提交」与重试，不缓存。

### D6. 通用反馈路由无条件注册，处置类别加迁移

边界反馈路由受 `FEATURE_STABLE_IDENTITY + FEATURE_RELATIONSHIP_MEMORY` 门控；通用反馈是投诉权，**不受开关影响**，在 `main.go` 中无条件注册。`risk_events.kind` 的 CHECK 通过迁移 `0029` 增加 `user_feedback`，不复用「越界反馈」类别；只放宽枚举，不改表结构。

### D7. 契约 2.5.0 纯增量

新增端点与枚举；旧客户端不受影响；`buildinfo`、`check-contracts.ps1`、`contracts/README.md` 同步。

## Risks / Trade-offs

- [无文本导致信息量有限] → 类别 + 事件编号足够触发人工复核；需要文本时另立数据类别合同。
- [类别映射过粗] → 映射集中可调，先保证可执行；后续按处置数据调整。
- [客户端入口只在设置页] → 本场可达性稍弱；演示可接受，后续可在控制面加入口。
- [人工不可用被误解为没人管] → 文案明确「暂不能转人工」并给退出路径，不承诺时间。

## Migration Plan

1. 契约先行；gateway 部署后端点可用。
2. 前端部署后入口出现；旧前端不受影响。
3. 回退：前端隐藏入口；gateway 下线端点；处置事件按既有治理保留。

## Open Questions

- 是否需要把反馈入口放进本场控制面（当前只做设置页）。
- 是否需要按类别配置不同的处置规则版本。

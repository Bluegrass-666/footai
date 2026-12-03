# Proposal

## Why

MVP 第 8 条要求基本的反馈与举报入口，`risk-action` 也要求投诉有入口并返回可执行结果。当前只有 `POST /v1/feedback/boundary`，只覆盖「越界」一种，客户端不可达；用户遇到事实错误、表达不当或体验问题时没有地方说，人工不可用时也没有可执行的退出路径。计划书需要展示一个完整的投诉闭环。

## What Changes

- 新增 `POST /v1/feedback`：`kind=feedback|report`，类别为事实错误、表达不当、体验问题、其他；不接收自由文本或 turn 关联。
- 只保存最小处置字段：类别、级别、规则版本、范围；**不保存自由文本、截图、录音或身份资料**。
- 复用既有幂等键与 `risk_events`；重复提交返回首次结果，不产生第二条处置事件。
- 响应包含 `accepted`、`event_id`、`human_support`、`exits`、`message`；人工不可用时如实说明，不承诺响应时间。
- 客户端在设置/本场提供两步入口：选类别 → 提交 → 看到结果与退出路径。
- 契约 2.5.0（纯增量）。
- **不包含**：用户对用户举报、公开曝光、拉黑、附件、自由文本、人工 SLA。

## Capabilities

### New Capabilities

- `user-feedback`: 反馈/举报的入口、类别、最小处置字段、幂等、结果与退出路径，以及不保存用户内容的边界。

### Modified Capabilities

无。`risk-action` 已定义投诉入口与人工升级边界，本变更实现其通用入口，不改变其要求。

## Impact

- **契约**：`packages/contracts/openapi/openapi.yaml` 新增路径与 schema；`info.version` 2.5.0。
- **gateway**：新增处理器，复用 `checkIdem`、`CreateRiskEvent`、`HUMAN_SUPPORT_MODE` 文案与退出路径。
- **客户端**：设置页新增「反馈与举报」入口与结果态；不新增依赖。
- **数据**：不新增表、不新增用户数据类别；迁移 `0029` 只放宽 `risk_events.kind` 枚举以容纳 `user_feedback`，仍只写最小字段。
- **开关**：通用反馈入口无条件注册，不依赖关系/身份能力开关；边界反馈保持原门控。
- **不受影响**：事实域、companion、director、voice、tts、privacy 删除语义、`FEATURE_*` 默认值。
- **风险**：无自由文本会让反馈信息量有限；若产品需要文本，必须先定数据类别与保留，属另立合同。

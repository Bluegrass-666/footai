# user-feedback Specification

## Purpose

定义用户提交反馈或举报的入口、类别、最小处置字段与结果说明，使用户在遇到事实错误、表达不当或体验问题时能两步提交并看到可执行的下一步，同时不新增用户内容存储。

## Requirements

### Requirement: 反馈与举报 MUST 有可两步到达的入口且不要求身份

用户 MUST 能在本场或设置中通过不超过两步选择类别并提交；入口 MUST 对游客可用，MUST NOT 要求身份升级、解释原因或保持会话。类别 MUST 至少覆盖事实错误、表达不当、体验问题与其他。

#### Scenario: 游客提交

- **WHEN** 游客选择「事实错误」并提交
- **THEN** 请求被受理，不要求身份或长文说明

#### Scenario: 两步到达

- **WHEN** 用户打开反馈入口
- **THEN** 选择类别后即可提交，无需额外步骤

### Requirement: 提交 MUST 只保存最小处置字段

处置记录 MUST 只含类别、级别、规则版本与范围；MUST NOT 保存自由文本、截图、录音、用户身份、会话标识、输入原文或 turn 关联。提交只接收 `kind` 与 `category`。

#### Scenario: 无用户内容落库

- **WHEN** 提交一条「表达不当」反馈
- **THEN** 处置事件只有类别、级别、规则版本与范围，没有文本或身份字段

#### Scenario: 日志

- **WHEN** 查看该请求的日志
- **THEN** 只有方法、路由、状态与耗时，没有反馈内容

### Requirement: 结果 MUST 可执行且人工不可用时如实说明

响应 MUST 返回是否受理、处置事件编号、人工是否可用与可执行退出路径（结束本场、转文字、关闭表达）。人工不可用时 MUST 明确说明且 MUST NOT 承诺响应时间；MUST NOT 以角色口吻回应投诉。

#### Scenario: 人工不可用

- **WHEN** `HUMAN_SUPPORT_MODE` 未开启
- **THEN** 响应说明暂不能转人工，并给出结束、转文字与关闭表达的路径

### Requirement: 重复提交 MUST 幂等

同一会话、同一幂等键与同一请求体 MUST 返回首次结果，MUST NOT 产生第二条处置事件；同键不同请求 MUST 返回 `409 idempotency_conflict`。

#### Scenario: 重复提交

- **WHEN** 用户重复点击提交
- **THEN** 返回首次的事件编号，处置记录仍只有一条

### Requirement: 处置记录 MUST 跟随既有生命周期

处置记录 MUST 按 R4 受限责任保留；会话删除或到达保留期后 MUST 停止引用，MUST NOT 进入角色记忆或跨场召回。

#### Scenario: 删除本场

- **WHEN** 用户删除本场会话
- **THEN** 反馈不再与该会话关联，也不被角色引用

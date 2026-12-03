# source-registry Specification

## Purpose
定义赛事数据来源的登记、许可范围与等级，使任何输入在进入系统前都有明确的可用边界、复核责任与替代路径。

## Requirements

### Requirement: 来源 MUST 先登记再使用

任何来源 MUST 在 `fact_sources` 有登记卡，包含名称、法律主体、S 等级、许可范围、允许资料类型、覆盖赛事、更新方式、复核与到期日期、联系人、替代来源与状态。未登记来源 MUST NOT 被适配器读取或写入赛程。

#### Scenario: 未登记来源

- **WHEN** 适配器收到一个不在 `fact_sources` 的 `source_id`
- **THEN** 拒绝执行，记录错误，不产生场次或变更

#### Scenario: 首轮等级

- **WHEN** 来源用于本轮静态赛程
- **THEN** 其等级 MUST 为 S1，且 `allowed_data` 只含场次与时间

### Requirement: 等级 MUST 按来源与资料类型生效

来源等级 MUST 按"来源 × 资料类型 × 赛事范围"解释；许可、字段或覆盖变化 MUST 使来源回到 `review`，在重新确认前收缩到已允许范围。

#### Scenario: 许可收缩

- **WHEN** 来源的许可范围从"场次+时间"缩为"场次"
- **THEN** 状态变为 `review`，时间字段停止写入与展示

#### Scenario: 动态等级未启用

- **WHEN** 真实来源登记为 S2 或以上且未完成动态准入
- **THEN** 仍不得写入动态候选

#### Scenario: 合成回放来源

- **WHEN** 来源 `synthetic=true` 且等级为 S3，用于演示回放
- **THEN** MAY 驱动动态候选，并受 `fact-stream-ingestion` 约束

### Requirement: 适配器 MUST NOT 传递用户资料

来源查询与适配器输入 MUST 只含完成赛程查询所需的场次/赛事/时间上下文；MUST NOT 含用户身份、会话、偏好、观察、语音或设备资料。

#### Scenario: 查询参数检查

- **WHEN** 构造来源请求
- **THEN** 参数中不存在 `subject_id`、`session_id`、偏好或观察字段

### Requirement: 登记卡 MUST 可复核与退出

每个来源 MUST 记录复核日期、到期日、替代来源与 `state`；到期或长期不达标时 MUST 能进入 `stopped`，并停止新查询与写入。

#### Scenario: 到期

- **WHEN** `expires_at` 已过
- **THEN** 来源进入 `stopped`，刷新被拒绝，列表只保留已确认信息

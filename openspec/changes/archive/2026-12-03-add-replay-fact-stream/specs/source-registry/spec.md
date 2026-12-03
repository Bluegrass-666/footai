# Spec Delta

## MODIFIED Requirements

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

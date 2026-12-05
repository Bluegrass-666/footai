# Spec Delta

## MODIFIED Requirements

### Requirement: 启动结果 MUST 可观测且不含用户数据

启动成功 MUST 返回 `replay_id`、`match_id` 与 `started_at`。服务端日志 MUST 只记录
`match_id`、`replay_id` 与结果，MUST NOT 记录请求体。该入口 MUST NOT 写入任何用户资料域
或隐私域数据。

启动成功 MUST 额外返回本场的 `speed`（比赛分钟/真实秒）与 `duration_minutes`（本场总分钟），
供客户端展示比赛时钟；这两个字段 MUST 来自脚本本身，MUST NOT 由服务端按下发时的状态推算。

#### Scenario: 成功启动

- **WHEN** 合法请求启动一场有脚本的场次
- **THEN** 返回 `200` 与 `replay_id`
- **AND** 响应同时带 `speed` 与 `duration_minutes`
- **AND** 日志中没有请求体内容

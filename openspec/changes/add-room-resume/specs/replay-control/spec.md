# Spec Delta

## ADDED Requirements

### Requirement: 回放状态 MUST 可只读查询

系统 MUST 提供本场回放状态的只读查询：是否在跑、已进行的比赛分钟、本场倍速与总分钟。
查询 MUST NOT 改变任何状态，MUST NOT 写库。客户端 MUST 经会话级入口查询；
管理令牌 MUST 留在服务端。

#### Scenario: 有回放在跑

- **WHEN** 本场回放正在运行，客户端查询状态
- **THEN** 返回 `running=true`、`elapsed_minutes`、`speed`、`duration_minutes`

#### Scenario: 没有回放在跑

- **WHEN** 本场没有回放在运行
- **THEN** 返回 `running=false`，其余字段可缺省

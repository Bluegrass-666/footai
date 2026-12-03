# Spec Delta

## ADDED Requirements

### Requirement: 主动提醒 MUST 有会话级授权

资格判定 MUST 把 `allow_proactive` 作为受控输入；为 false 时 MUST 输出 `hold`，MUST NOT 产生投递。授权变化 MUST 推进控制版本，判定 MUST 重新读取最新值；MUST NOT 用默认值或其它会话的授权放行。

#### Scenario: 未授权判定

- **WHEN** 会话 `allow_proactive=false` 且存在已确认进球
- **THEN** 判定为 `hold`，原因记录 `proactive_not_allowed`

#### Scenario: 授权关闭后排队动作

- **WHEN** 用户在提醒排队期间关闭授权
- **THEN** 控制版本推进，排队动作在送达前核对时取消

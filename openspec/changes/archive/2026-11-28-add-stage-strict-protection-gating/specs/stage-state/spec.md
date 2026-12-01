# Spec Delta

## MODIFIED Requirements

### Requirement: 表演状态 MUST 只由已获准输入推导

表演状态 MUST 取 `baseline`、`awaiting`、`user_turn`、`quiet`、`closing`、`degraded` 之一（`reaction` 的合法输入在动作门之后）。推导 MUST 只读：当前会话控制（安静、低动态、可见性、结束、**防剧透档位**）、事实快照的确认状态、**用户是否刚在本场说过看到什么**、用户是否正在输入。优先级 MUST 为：结束 → 严格保护 → 安静/仅文字/低动态/隐藏 → 用户观察或输入 → 待确认/冲突/未知 → 基线。MUST NOT 读取候选事实、情绪推断、使用时长或任何跨场信号。

#### Scenario: 待确认推导为等待

- **WHEN** 快照存在待确认或冲突槽位
- **THEN** 状态为 `awaiting`，不出现任何结论性动作

#### Scenario: 用户正在输入

- **WHEN** 用户提交了一次文字提问
- **THEN** 状态至少为 `user_turn`，不插入比赛式大动作

#### Scenario: 安静或结束

- **WHEN** 用户选择安静、仅文字、低动态或结束
- **THEN** 状态为 `quiet` 或 `closing`，不产生自动动作

#### Scenario: 严格保护

- **WHEN** 本场防剧透档位为 `strict`
- **THEN** 状态为 `quiet`，不产生任何自动动作，即使事实已确认

#### Scenario: 用户观察

- **WHEN** 用户在本场刚说过自己看到了什么
- **THEN** 状态为 `user_turn`，不插入比赛式大动作，观察也不被当作事实

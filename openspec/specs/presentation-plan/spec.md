# presentation-plan Specification

## Purpose

定义一次表演从"服务端想演"到"用户真的看到"之间的受控过程：计划由谁签发、什么时候作废、客户端在播放前核对什么、以及旧计划、晚到取消、重复抵达与事实更正如何收敛。它存在的理由是让乱序与竞态只能导致"少演一次"，永远不会导致"演错一次"。

## Requirements

### Requirement: 表演计划 MUST 由服务端签发

客户端 MUST NOT 自行拼装或改写表演计划。计划 MUST 含 `presentation_id`、`session_id`、`control_version`、`fact_snapshot_version`、`stage_state`、`action_id`、`intensity`、`expires_at` 与 `fallback`。字段缺失的计划 MUST 被视为无效，客户端 MUST NOT 渲染。

#### Scenario: 字段缺失

- **WHEN** 客户端取到的计划缺少 `control_version` 或 `expires_at`
- **THEN** 不呈现任何动作，回执 `degraded`

#### Scenario: 客户端自拼

- **WHEN** 页面层试图用自定义动作标识调用呈现
- **THEN** 拒绝执行；动作只能来自服务端签发的计划

### Requirement: 计划 MUST 有时效且过期不呈现

每份计划 MUST 带绝对到期时刻；超过时效后 MUST NOT 被呈现，即使客户端刚刚取到。取计划到播放之间的间隔超过时效时，MUST 静默丢弃并回执 `ignored_stale`。

#### Scenario: 过期计划

- **WHEN** 取到一份已经超过 `expires_at` 的计划
- **THEN** 不播放，回执 `ignored_stale`

### Requirement: 取消 MUST 永久生效

取消一份计划后，同一 `presentation_id` MUST 永久失效；此后再取到该计划 MUST 返回已取消状态，客户端 MUST NOT 呈现。

#### Scenario: 取消后重取

- **WHEN** 计划被取消后又通过拉取再次取到
- **THEN** 仍视为已取消，不播放

#### Scenario: 取消先到、计划后到

- **WHEN** 取消先抵达而后计划才被取到
- **THEN** 保持取消，不恢复动作

### Requirement: 客户端 MUST 逐条核对八项资格

播放前 MUST 核对：会话仍有效；控制版本与计划一致；可见性不是 `hidden`/`closed`；低动态与强度允许该动作；事实版本仍有效或动作不含事实结论；用户不在安静/结束/输入中；未超时效与冷却；所需资产已通过检查。任一不满足 MUST NOT 播放，并按原因回执。

#### Scenario: 控制版本变化

- **WHEN** 用户切了可见性，控制版本已推进
- **THEN** 旧计划作废，回执 `ignored_stale`

#### Scenario: 资产未就绪

- **WHEN** 计划引用的资产未通过检查
- **THEN** 退到静态并回执 `degraded`，不影响文字与控制

### Requirement: 五类乱序 MUST 收敛到更保守的结果

旧计划晚到、取消先到计划后到、同一计划重复抵达、事实版本变化、切换低动态——五种情况 MUST 收敛到"不播放"或"立即停止"，MUST NOT 出现"先演出来再补解释"。

#### Scenario: 重复抵达

- **WHEN** 同一 `presentation_id` 被重复取到
- **THEN** 只执行一次，其余回执 `ignored_stale`

#### Scenario: 事实在播放中更正

- **WHEN** 事实快照版本在计划有效期内变化
- **THEN** 该计划立即失效，涉及旧结论的动作停止

#### Scenario: 切低动态

- **WHEN** 播放中切换低动态
- **THEN** 超出新上限的动作立即停止，不等片段播完

### Requirement: 回执 MUST 只含结果码与版本

客户端上报的回执 MUST 只含 `presentation_id`、结果码（`applied`/`cancelled`/`degraded`/`failed`/`ignored_stale`）与相关版本；MUST NOT 含用户内容、观看进度或情绪推断。服务端 MUST NOT 用回执推断用户偏好。

#### Scenario: 回执内容

- **WHEN** 客户端上报一次失败
- **THEN** 记录只有计划标识、结果码与版本，没有用户内容

### Requirement: 暂停生效时 MUST NOT 签发或执行计划

签发计划前 MUST 读取该场次的有效暂停与 `safety_version`。对应开关暂停时 MUST NOT 签发该类型的计划；已签发未执行的计划 MUST 取消或过期；客户端核对资格时 MUST 拒绝处于暂停的计划。

#### Scenario: 暂停期间请求计划

- **WHEN** 声音暂停生效后客户端请求新的声音计划
- **THEN** 不签发声音计划，回退到静态或文字

#### Scenario: 暂停前已签发的计划

- **WHEN** 计划签发后声音被暂停，计划尚未执行
- **THEN** 该计划被取消，客户端取到后不播放

# Spec Delta

## MODIFIED Requirements

### Requirement: 动作 MUST 只从目录取

每次呈现 MUST 引用目录中的 `action_id`；目录之外的标识 MUST 一律视为 `no_motion`。动作 MUST 以服务端签发的表演计划形式下发，客户端 MUST NOT 用裸标识自行触发。目录项 MUST 含触发条件、强度（L0/L1）、最大时长、禁止情境与回退动作。目录 MUST NOT 收录 L2/L3 动作，直到动作门放行。

#### Scenario: 目录外标识

- **WHEN** 请求一个不在目录里的 `action_id`
- **THEN** 不播放任何动作，状态保持当前值，返回值标为 `no_motion`

#### Scenario: 待确认下请求反应动作

- **WHEN** 状态为 `awaiting` 而请求的是反应类动作
- **THEN** 拒绝并保持等待，不因为是 L1 就放行

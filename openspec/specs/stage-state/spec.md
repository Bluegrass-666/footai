# stage-state Specification

## Purpose

定义角色在舞台上"处于什么状态、能做什么动作"：状态只由已确认事实与会话控制推导，动作只从目录里取，同一事实版本只反应一次，用户打断后同类动作在本场收缩。它存在的理由是让表演无法绕过事实门槛，也无法自我加码。

## Requirements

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

### Requirement: 动作 MUST 只从目录取

每次呈现 MUST 引用目录中的 `action_id`；目录之外的标识 MUST 一律视为 `no_motion`。动作 MUST 以服务端签发的表演计划形式下发，客户端 MUST NOT 用裸标识自行触发。目录项 MUST 含触发条件、强度（L0/L1）、最大时长、禁止情境与回退动作。目录 MUST NOT 收录 L2/L3 动作，直到动作门放行。

#### Scenario: 目录外标识

- **WHEN** 请求一个不在目录里的 `action_id`
- **THEN** 不播放任何动作，状态保持当前值，返回值标为 `no_motion`

#### Scenario: 待确认下请求反应动作

- **WHEN** 状态为 `awaiting` 而请求的是反应类动作
- **THEN** 拒绝并保持等待，不因为是 L1 就放行

### Requirement: 同一事实版本 MUST 只反应一次

同一 `fact_snapshot_version + action_id` MUST 只执行一次；重复投递、重连或资料重发 MUST NOT 产生第二次动作。不同动作之间 MUST 有独立冷却。

#### Scenario: 重复投递

- **WHEN** 同一快照版本与动作标识被投递两次
- **THEN** 第二次被忽略，不播放

#### Scenario: 冷却中

- **WHEN** 上一个同类动作仍在冷却窗口内
- **THEN** 新请求被拒绝或降级为 `no_motion`

### Requirement: 用户打断 MUST 收缩本场同类动作

用户在动作期间打断（停止、安静、隐藏、低动态、结束）后，本场 MUST 收缩同类动作，MUST NOT 把打断理解为"动作不够有趣"而加大强度。

#### Scenario: 打断后

- **WHEN** 用户在动作播放期间选择安静
- **THEN** 该动作当场停止，后续同类动作在本场不再触发

### Requirement: 状态与动作 MUST 在可见性收缩时同步降级

可见性变为 `hidden`、`closed`，或低动态开启时，状态 MUST 进入 `quiet`/`degraded`，动作 MUST 停止且不补播。

#### Scenario: 隐藏后

- **WHEN** 用户把可见性切到隐藏
- **THEN** 状态进入 `quiet`，不再产生动作

### Requirement: 目录 MUST 与资产台账互相对齐

目录中每个动作引用的资产 MUST 在 `packages/assets/ledger.json` 中存在、未过期，并带 `fallback_asset`；缺失或过期的资产 MUST 使该动作不可用（`no_motion`），MUST NOT 回退到更强的替代素材。

#### Scenario: 资产缺失

- **WHEN** 某动作引用的资产在台账中缺失
- **THEN** 该动作不可用，状态退到静态；`check-assets.ps1` 报错

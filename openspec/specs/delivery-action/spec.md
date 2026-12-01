# delivery-action Specification

## Purpose

定义一次表达从"判定通过"到"送达或作废"的生命周期，使主动送达有记录、有队列、有统一撤回入口，并且在出事时能回答是哪一版控制、哪一版事实让它失效。

## Requirements

### Requirement: 投递动作 MUST 只由一次 deliver 判定产生

只有资格引擎返回 `deliver` 时，才允许建立投递动作。动作 MUST 绑定该次判定的记录标识、建立时的控制版本与事实版本、以及一个绝对过期时刻。`hold`、`silent`、`replace`、`cancel`、`need_user_confirmation` 一律 MUST NOT 产生新的投递动作。

#### Scenario: 判定为 hold

- **WHEN** 资格引擎对一条关键事件返回 `hold`
- **THEN** 不建立投递动作，只保留判定记录

#### Scenario: 判定为 deliver

- **WHEN** 资格引擎返回 `deliver`
- **THEN** 建立一条投递动作，携带判定记录标识、控制版本、事实版本与过期时刻

### Requirement: 送达前 MUST 重新核对控制与事实版本

动作从 `queued` 变 `delivered` 之前，系统 MUST 重新读取本场当前控制版本与事实版本。任一版本与动作记录不一致时，MUST NOT 送达，并按差异类型收敛为 `cancelled` 或 `replaced`。

#### Scenario: 排队期间用户静音

- **WHEN** 动作在队列中，用户切换安静模式导致控制版本推进
- **THEN** 该动作不送达，终态为 `cancelled`，原因码记录控制版本变化

#### Scenario: 排队期间事实被更正

- **WHEN** 动作在队列中，事实版本推进且新版本替换了旧结论
- **THEN** 旧动作标记为 `replaced`，新版本动作（如仍需表达）单独入队

### Requirement: 用户控制 MUST 立即取消未送达动作

静音、结束本场、删除请求与防剧透档位收紧 MUST 让本会话所有未送达动作在同一次请求内失效。取消 MUST 幂等：同一动作重复取消结果不变，MUST NOT 产生额外记录或二次送达。

#### Scenario: 结束本场

- **WHEN** 会话被结束，队列中仍有动作
- **THEN** 这些动作全部变为 `cancelled`，之后读取列表不再返回可送达项

#### Scenario: 重复取消

- **WHEN** 同一动作被连续取消两次
- **THEN** 两次结果相同，库里仍只有一条动作记录

### Requirement: 过期 MUST 静默且不补发

动作超过自己的过期时刻仍未送达时 MUST 收敛为 `expired`；系统 MUST NOT 在依赖恢复、重连或用户回到页面时补发过期动作。

#### Scenario: 错过窗口

- **WHEN** 动作在过期时刻之后才被处理
- **THEN** 终态为 `expired`，用户端不会看到这条内容

#### Scenario: 依赖恢复

- **WHEN** 依赖从异常恢复，队列里存在已过期动作
- **THEN** 只做清理，不重新投递

### Requirement: 只读列表 MUST 只返回本会话可见动作

`GET /v1/watch-sessions/{id}/deliveries` MUST 只返回该会话的动作，且 MUST NOT 包含候选内容、来源账号、其它会话的动作或可重建观看进度的细粒度轨迹。结束或删除的会话 MUST 返回空列表而不是历史内容。

#### Scenario: 换会话读取

- **WHEN** 用另一个会话标识读取
- **THEN** 只返回该会话自己的动作，看不到别人的

#### Scenario: 会话已删除

- **WHEN** 会话已删除后读取列表
- **THEN** 返回空列表，不返回删除前的动作内容

### Requirement: 每个动作 MUST 能解释为什么没送达

每条动作 MUST 以可枚举的终态收尾（`delivered`/`cancelled`/`replaced`/`expired`/`silent`），并记录原因码。系统 MUST 能回答"这条为什么没发"，且解释 MUST NOT 依赖用户原始观察文本。

#### Scenario: 事后复核

- **WHEN** 复盘一条未送达的动作
- **THEN** 能看到终态、原因码、判定时的控制版本与事实版本

#### Scenario: 不得推测原因

- **WHEN** 动作因版本不一致被取消
- **THEN** 原因码指向具体版本差异，而不是泛化为"系统原因"

### Requirement: 暂停生效时未送达动作 MUST 取消

暂停对应开关后，已排队未送达的自动动作 MUST 取消且 MUST NOT 补发；取消 MUST 永久生效，同一动作标识不得在解除暂停后复活。判定 MUST 只看对应开关：动作暂停影响动作，声音暂停 MUST NOT 取消或阻断舞台动作。

#### Scenario: 暂停后排队动作

- **WHEN** 一条自动动作已排队但尚未送达时动作暂停生效
- **THEN** 该动作被取消，解除暂停后也不补发

#### Scenario: 暂停后读取动作列表

- **WHEN** 动作暂停生效后读取该会话的动作列表
- **THEN** 仍处于排队状态的动作返回为已取消，解除暂停后也不再出现

#### Scenario: 只有声音暂停

- **WHEN** 只有声音暂停生效、动作未暂停
- **THEN** 舞台动作照常入队与送达，不受声音开关影响

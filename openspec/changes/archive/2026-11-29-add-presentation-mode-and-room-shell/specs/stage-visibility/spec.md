# Spec Delta

## MODIFIED Requirements

### Requirement: 可见性 MUST 只有三档且默认最保守

舞台可见性 MUST 取 `hidden`、`static`、`compact` 之一，并 MUST 由呈现模式派生（见 `presentation-mode`）；用户 MUST NOT 直接选择三档。默认模式 `quiet` 对应 `static`，MUST NOT 默认进入 `compact`。`hidden` 表示不呈现任何角色画面，`static` 表示静态标识与文字状态，`compact` 表示静态标识加上允许目录内的极轻微动作（L0/L1）。

#### Scenario: 首次进入

- **WHEN** 新建本场会话并读取舞台状态
- **THEN** 可见性为 `static`，不出现任何连续动作

#### Scenario: 切到隐藏

- **WHEN** 用户选择 `text_first` 模式（其派生结果为隐藏）
- **THEN** 舞台状态为 `hidden`，客户端在 200 毫秒内不再呈现角色组件

#### Scenario: 非法取值

- **WHEN** 请求写入三档之外的可见性
- **THEN** 返回 `400 bad_request`，当前可见性不变

#### Scenario: 紧凑档的差别

- **WHEN** 用户选择 `compact` 模式且目录里有可用的 L1 动作
- **THEN** 紧凑档可以播放目录内的 L1 动作，`quiet` 模式仍然只有静态标识

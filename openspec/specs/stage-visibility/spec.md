# stage-visibility Specification

## Purpose

定义角色"在不在屏幕上"这件事：三档可见性各自的语义、默认值与切换的即时性，以及它与会话结束、删除、共享显示的收敛关系。它存在的理由是让表演层的每一次出现都由用户的选择决定，而不是由内容热度或渲染就绪决定。

## Requirements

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

### Requirement: 切换 MUST 在本地先生效

用户切换可见性时，客户端 MUST 先停止当前呈现再向服务端上报；MUST NOT 等待网络往返。上报失败时 MUST 保持更保守的本地状态，并在下一次读写时收敛。

#### Scenario: 断网时隐藏

- **WHEN** 网络不可用且用户点击隐藏
- **THEN** 角色立即消失，文字与结束仍可用，不出现错误弹窗

#### Scenario: 重复切换

- **WHEN** 用户连续切换两次可见性
- **THEN** 以最后一次为准，旧版本的回执 MUST NOT 覆盖新状态

### Requirement: 会话边界 MUST 自动收敛可见性

会话结束、会话删除、切换到共享显示或共享可见性时，舞台 MUST 自动进入更保守状态（结束与删除为 `closed`，共享显示为 `hidden`），并 MUST NOT 接受新的表演计划。恢复 MUST 由用户重新选择，页面重开不得自动恢复旧呈现。

#### Scenario: 切共享显示

- **WHEN** 会话切到共享显示
- **THEN** 舞台为 `hidden`，服务端拒绝私人舞台读取，界面不展示角色

#### Scenario: 结束本场

- **WHEN** 用户结束本场
- **THEN** 舞台为 `closed`，此后提交的任何表演计划都被拒绝

#### Scenario: 页面重开

- **WHEN** 用户重新打开房间页
- **THEN** 按当前会话的舞台状态呈现，不恢复更早的选择

### Requirement: 可见性 MUST NOT 影响事实与资料范围

可见性只决定角色画面是否存在。任何可见性取值下，事实状态、文字、提问、静音、结束、反馈与无障碍路径 MUST 等价可用；可见性 MUST NOT 写入表达许可卡、关系状态、偏好或任何用户资料。

#### Scenario: 隐藏后核心任务

- **WHEN** 可见性为 `hidden`
- **THEN** 用户仍能查看确认状态、提问、静音、结束与反馈

#### Scenario: 可见性不进用户资料

- **WHEN** 查询偏好、许可或关系状态
- **THEN** 其中不出现可见性字段

### Requirement: 共享显示 MUST 优先于舞台选择

共享显示或共享可见性下，无论用户此前选择哪一档，舞台 MUST 为 `hidden`，且 MUST NOT 通过任何前端隐藏之外的手段绕过（服务端 MUST 拒绝私人舞台读取）。

#### Scenario: 共享下读取舞台

- **WHEN** 会话处于共享显示且请求读取舞台状态
- **THEN** 返回 `403 unauthorized_scope`，界面不展示角色

### Requirement: 客户端接口 MUST 窄且可回执

舞台组件 MUST 只暴露 `configureStage`、`hideStage`、`disposeSession` 三个入口（后续轮次可加计划相关入口），每次调用 MUST 返回 `applied`、`ignored_stale`、`cancelled`、`degraded`、`failed` 之一。渲染层 MUST NOT 根据文本内容自行决定呈现。

#### Scenario: 过期配置

- **WHEN** 收到版本低于当前配置的舞台状态
- **THEN** 返回 `ignored_stale`，保持当前更保守状态

#### Scenario: 组件不可用

- **WHEN** 占位组件初始化失败
- **THEN** 按 `hidden` 处理并返回 `degraded`，文字与控制不受影响

### Requirement: 降级 MUST 自动且只向保守方向

舞台因控制、共享显示、会话结束或组件异常降级时 MUST 写一条 `stage.degraded`（只含原因类别与版本，不含用户内容）。降级 MUST NOT 用动画或音效替代说明，MUST NOT 补播错过的呈现。

#### Scenario: 异常降级

- **WHEN** 舞台因组件异常降级
- **THEN** 写一条 `stage.degraded`，界面给中性说明，文字仍可用

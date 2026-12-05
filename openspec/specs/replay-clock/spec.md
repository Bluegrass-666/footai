# replay-clock Specification

## Purpose

定义舞台右上角比赛时钟的可见行为：什么时候出现、从哪开始、按什么速度走、什么时候停。
它只解决「现在第几分钟」的展示问题，不参与任何事实、提醒或播报的时序。

## Requirements

### Requirement: 时钟 MUST 按本场倍速走且只在回放期间显示

时钟 MUST 只在用户点过「点击回放」之后显示；未点回放 MUST NOT 显示。
走针速度 MUST 等于服务端给出的本场 `speed`（比赛分钟/真实秒），
MUST NOT 由客户端自行猜测或按比分推算。

#### Scenario: 90 分钟场次

- **WHEN** 点回放，`speed=0.15`
- **THEN** 每 1 秒真实时间时钟前进 9 秒比赛时间，10 分钟后到 90:00

#### Scenario: 120 分钟场次

- **WHEN** 点回放，`speed=0.2`
- **THEN** 每 1 秒前进 12 秒比赛时间，10 分钟后到 120:00

#### Scenario: 未点回放

- **WHEN** 用户只在房间里看，没有点回放
- **THEN** 不显示时钟

### Requirement: 时钟 MUST 在终场与结束时停住

终场事件出现后时钟 MUST 停在本场总时长（90:00 或 120:00）；
用户结束本场、删除本场或会话结束时 MUST 立即停止并隐藏。

#### Scenario: 终场

- **WHEN** 回放推进到 match_end
- **THEN** 时钟停在 90:00 / 120:00，不再走动

#### Scenario: 结束本场

- **WHEN** 用户结束本场
- **THEN** 时钟立即停止

### Requirement: 拿不到倍速 MUST 隐藏而不是猜

启动响应缺少 `speed` 或 `duration_minutes` 时，时钟 MUST 隐藏；
MUST NOT 用默认倍速兜底。

#### Scenario: 字段缺失

- **WHEN** 响应里没有 `speed`
- **THEN** 右上角不出现时钟

### Requirement: 时钟 MUST 可被读屏读出且不写状态

时钟 MUST 向读屏暴露「比赛第 X 分钟」；MUST NOT 写入任何持久化状态，
MUST NOT 作为事实来源参与提醒、解说或比分。

#### Scenario: 读屏

- **WHEN** 时钟显示 37:20
- **THEN** 读屏读出「比赛第 37 分钟」

#### Scenario: 仅展示

- **WHEN** 时钟在走
- **THEN** 不产生任何写入、提醒或解说

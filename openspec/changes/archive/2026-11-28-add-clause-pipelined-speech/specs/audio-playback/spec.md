# Spec Delta

## ADDED Requirements

### Requirement: 多段音频 MUST 按序播放且不留重叠

同一回合的多段音频 MUST 按段序号顺序播放；相邻两段之间 MUST NOT 重叠，也 MUST NOT 因提前到达而被丢弃。只有最后一段播完，播放状态才 MUST 进入 `ended`。

#### Scenario: 第二段先就绪

- **WHEN** 首段正在播放，第二段先达到可播放状态
- **THEN** 第二段排队等待，首段播完后立即接上

#### Scenario: 全部结束

- **WHEN** 最后一段播放完毕
- **THEN** 播放状态进入 `ended`，面板恢复可发送

### Requirement: 停止与结束 MUST 清空播放队列

用户停止、静音、结束本场时，正在播放的音频 MUST 立即停止，队列中未播放的段 MUST 被丢弃，且 MUST NOT 在之后补播。

#### Scenario: 首段播放中停止

- **WHEN** 首段播放时用户点停止
- **THEN** 立即静音，第二段不再播放，状态为 `stopped`

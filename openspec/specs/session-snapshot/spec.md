# session-snapshot Specification

## Purpose

定义本会话可见的最小状态快照，让客户端能渲染"当前能不能说、说了什么、为什么不说"，而不必自己拼事实、档位与投递策略。

## Requirements

### Requirement: 会话快照 MUST 组合事实状态、比分、档位与投递策略

`GET /v1/watch-sessions/{id}/snapshot` MUST 返回：事实状态（`confirmed`/`waiting`/`conflicted`/`corrected`/`unavailable` 之一）、比分、防剧透档位、投递策略与一句边界说明。事实部分 MUST 来自 facts 的当前公开投影，MUST NOT 由网关自行推算或缓存超过 5 秒。

#### Scenario: 正常读取

- **WHEN** 会话活动且事实已确认
- **THEN** 返回带比分的快照，档位与投递策略与当前会话控制一致

#### Scenario: facts 不可达

- **WHEN** facts 服务不可达
- **THEN** 返回 `unavailable` 状态与说明，MUST NOT 用上一次的比分冒充当前值

### Requirement: 未知比分 MUST NOT 用 0:0 冒充

比分未知、仍在确认或不可用时，比分字段 MUST 为空，事实状态 MUST 为 `waiting`/`conflicted`/`unavailable` 之一。MUST NOT 用 `0:0`、`0` 或任何默认值填充。

#### Scenario: 比赛尚未开始

- **WHEN** 快照来源于 `waiting` 状态
- **THEN** 比分字段为 null，客户端据此显示等待而不是 0:0

#### Scenario: 冲突未裁决

- **WHEN** 存在 open 冲突簇
- **THEN** 事实状态为 `conflicted`，比分保持为空

### Requirement: 快照 MUST 带版本且同源

快照 MUST 返回事实版本与生成时刻。同一时刻连续两次读取，在事实未变时 MUST 返回相同版本；事实推进后 MUST 返回更高版本，MUST NOT 回退到旧版本。

#### Scenario: 连续读取

- **WHEN** 事实未变化时连续读取两次
- **THEN** 两次版本相同

#### Scenario: 事实推进

- **WHEN** 事实版本从 42 推进到 43
- **THEN** 快照返回 43，且不会再次返回 42

### Requirement: 快照 MUST NOT 泄露候选与来源

快照 MUST NOT 包含候选事件内容、来源账号标识、冲突成员明细或其它会话的数据。投递策略只能表达"会等确认""会按档位处理已确认更新"这类边界，MUST NOT 出现"已与你的直播同步"一类无法证明的说法。

#### Scenario: 存在候选

- **WHEN** 账本里有未确认的进球候选
- **THEN** 快照只说当前状态，不出现候选内容或来源

#### Scenario: 文案边界

- **WHEN** 客户端渲染投递策略说明
- **THEN** 说明只描述按档位如何处理已确认更新，不断言与用户转播同步

### Requirement: 会话结束后 MUST 返回终态

会话已结束或已删除时，快照 MUST 返回会话终态并清空投递策略，MUST NOT 继续返回可送达内容或让客户端以为还能收到更新。

#### Scenario: 结束本场后读取

- **WHEN** 会话已结束
- **THEN** 返回 `ended` 状态，投递策略为空，客户端据此禁用相关入口

### Requirement: 快照 MUST 暴露安全开关

场次快照与会话快照 MUST 包含 `safety`：`voice`、`action`、`proactive` 三个布尔值与 `safety_version`。MUST NOT 包含运营人员、理由类别或候选内容。客户端读取到对应开关暂停时 MUST 停止该类型播放，并保留文字与控制入口。

#### Scenario: 暂停后的下一次读取

- **WHEN** 声音暂停生效
- **THEN** 快照 `safety.voice` 为 true，客户端停止声音，文字仍可读

#### Scenario: 解除暂停

- **WHEN** 恢复确认完成
- **THEN** 快照 `safety.voice` 为 false，`safety_version` 递增

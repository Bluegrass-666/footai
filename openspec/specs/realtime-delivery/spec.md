# realtime-delivery Specification

## Purpose

定义连接建立后如何先给出当前状态、再按订阅序号交付变化，以及确认、去重、续接与交付前取消如何保证“到达”不等于“应当呈现”。

## Requirements

### Requirement: 订阅 MUST 先快照后增量

订阅被接受后，服务 MUST 先发送 `snapshot` 基线，客户端 MUST 用 `snapshot_ack` 确认后才开始收到增量。没有确认前 MUST NOT 发送状态关键增量。

#### Scenario: 首次进入本场

- **WHEN** 客户端首次订阅并确认快照
- **THEN** 先收到快照，再按顺序收到其后发生的变化

#### Scenario: 未确认快照

- **WHEN** 客户端尚未发送 `snapshot_ack`
- **THEN** 服务不发送状态关键增量

### Requirement: 信封 MUST 携带标识与三套版本

每条消息 MUST 含 `message_id`、`topic`、`subscription_id`、`sequence`、`snapshot_version`、`control_version`、`issued_at` 与 `expires_at`。`sequence` MUST 只在同一订阅内递增，MUST NOT 用于比较不同主题或会话。

#### Scenario: 同一订阅内的序号

- **WHEN** 一个订阅连续收到两条变化
- **THEN** 两条的 `sequence` 递增，且都带当前的快照与控制版本

### Requirement: 状态关键消息 MUST 应用层确认

状态关键与任务关键消息 MUST 在客户端完成范围核验、版本比较与本地应用后确认；确认 MUST 只表示“已安全处理”，MUST NOT 表示“用户已阅读”。可丢弃呈现 MUST NOT 因未确认而被无限重发。

#### Scenario: 重复消息重放

- **WHEN** 同一 `message_id` 再次抵达
- **THEN** 客户端确认但不重复呈现，服务端可以安全地不重发

#### Scenario: 可丢弃呈现过期

- **WHEN** 一条低强度呈现超过 `expires_at`
- **THEN** 服务端不补发，客户端不显示

### Requirement: 去重与跳号 MUST 收敛到快照

客户端 MUST 丢弃低于当前快照版本的增量，MUST NOT 回退比分或时间线；发现序号跳号 MUST 进入“正在同步”并重取快照，MUST NOT 猜测缺失内容。同一序号内容冲突 MUST 视为协议错误并中止订阅。

#### Scenario: 旧版本晚到

- **WHEN** 一条 `snapshot_version` 低于当前值的消息到达
- **THEN** 客户端丢弃它，页面保持新状态

#### Scenario: 序号跳号

- **WHEN** 收到大于预期序号的增量
- **THEN** 客户端停止合并，重取快照后重新订阅

### Requirement: 续接 MUST 返回三种结果之一

续接请求 MUST 携带会话、订阅、最后序号、最后快照版本与控制版本；服务 MUST 返回 `resume_ok`、`snapshot_required` 或 `session_closed` 之一（会话已结束时以 `SESSION_ENDED` 错误表达）。`snapshot_required` 时 MUST NOT 补播缺口内的可丢弃呈现。

#### Scenario: 游标过期

- **WHEN** 断线期间序号超出保留窗口
- **THEN** 返回 `snapshot_required`，客户端清理局部队列并取快照

#### Scenario: 会话已结束

- **WHEN** 续接时会话已经结束
- **THEN** 返回 `session_closed`，客户端停止重连

### Requirement: 交付前 MUST 核验控制版本并执行取消

每次交付产生用户可见动作前，服务 MUST 比对当前控制版本与动作签发时的版本；不一致 MUST 取消并返回 `DELIVERY_CANCELLED`。静音、严格保护、结束、删除、事实撤回与风险收缩 MUST 按取消矩阵取消未送达动作，MUST NOT 以更轻的动作替代。

#### Scenario: 静音后排队动作

- **WHEN** 用户静音时仍有未送达的声音或口型动作
- **THEN** 这些动作被取消，订阅保留事实与文字

#### Scenario: 事实撤回

- **WHEN** 一条基于已撤回事实的动作尚未送达
- **THEN** 动作被取消，页面只显示最小更正与当前快照

### Requirement: 服务端 MUST 不持久化消息与游标

连接、订阅、序号与游标 MUST 只存在于进程内；重启 MUST 视为全部游标失效。服务 MUST NOT 将消息正文、用户观察或长期凭据写入存储或日志。

#### Scenario: 服务重启

- **WHEN** 实时服务重启后客户端发起续接
- **THEN** 返回 `snapshot_required`，不尝试恢复旧序号

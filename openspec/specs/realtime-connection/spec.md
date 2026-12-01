# realtime-connection Specification

## Purpose

定义客户端如何用短期、一次性、绑定会话与主题白名单的票据建立实时连接，以及未授权连接与请求被拒绝时的可见结果。

## Requirements

### Requirement: 票据 MUST 一次性、短期且绑定会话与主题

票据 MUST 绑定 `watch_session_id` 与允许主题，MUST 单次使用并在 60 秒内过期。重放、过期或不属于该会话的票据 MUST 返回 `TICKET_EXPIRED` 并拒绝建立连接。票据原文 MUST NOT 写入日志、URL 或长期存储。

#### Scenario: 无票据建立连接

- **WHEN** 客户端不带票据直接连接
- **THEN** 握手被拒绝，响应不包含任何主题名称或会话资料

#### Scenario: 重放已消费的票据

- **WHEN** 同一票据第二次用于连接
- **THEN** 返回 `TICKET_EXPIRED`，连接不建立

### Requirement: 握手 MUST 返回连接就绪与允许主题

票据被消费后，服务 MUST 返回 `connection_ready`，含连接标识、会话标识、允许主题与服务时间。连接成功 MUST NOT 自动授予任何订阅。

#### Scenario: 有效票据完成握手

- **WHEN** 客户端持有效票据连接
- **THEN** 收到 `connection_ready`，其中列出允许主题，且尚未收到任何增量

### Requirement: 订阅 MUST 逐主题授权

客户端 MUST 为每个主题单独发送 `subscribe`；服务 MUST 校验主题在票据白名单内并属于该会话。越权订阅 MUST 返回 `TOPIC_NOT_ALLOWED`，连接可以保留，但 MUST NOT 因此获得其它主题。

#### Scenario: 订阅未授权主题

- **WHEN** 客户端订阅票据白名单之外的主题
- **THEN** 返回 `TOPIC_NOT_ALLOWED`，该主题不产生任何消息

#### Scenario: 其它会话的主题

- **WHEN** 同一场次存在另一个会话，客户端尝试订阅其主题
- **THEN** 订阅被拒绝，只保留本会话允许的最小主题

### Requirement: 连接存续期间 MUST 复核会话

建立连接时 MUST 校验会话有效；连接期间 MUST 至少每 30 秒复核一次。会话结束、删除或授权变化 MUST 关闭对应主题或连接，MUST NOT 沿用旧授权继续推送。

#### Scenario: 会话结束后旧连接

- **WHEN** 会话被结束，旧连接仍有订阅
- **THEN** 服务关闭该连接并发送 `SESSION_ENDED`，客户端不再自动重连

#### Scenario: 删除屏障生效

- **WHEN** 会话或相关对象进入删除屏障
- **THEN** 引用该对象的主题停止交付，连接按错误语义关闭或收缩

### Requirement: 错误 MUST 映射为最小用户语言

`TICKET_EXPIRED`、`TOPIC_NOT_ALLOWED`、`RESUME_SNAPSHOT_REQUIRED`、`SESSION_ENDED`、`CONTROL_VERSION_STALE`、`DELIVERY_CANCELLED`、`RATE_LIMITED`、`PROTOCOL_INVALID` MUST 各自映射到固定用户语言与客户端动作。错误 MUST NOT 泄露主题清单、会话资料或内部细节。

#### Scenario: 错误响应不泄露范围

- **WHEN** 客户端用无效票据或越权主题发起请求
- **THEN** 响应只有错误标识与最小说明，不包含其它主题或会话标识

### Requirement: 开关关闭时实时入口 MUST 不存在

`FEATURE_REALTIME` 未开启时，票据路由 MUST 返回 404，实时握手 MUST 不可用；客户端 MUST 回落到轮询与文字路径，行为与今天一致。

#### Scenario: 默认关闭

- **WHEN** `FEATURE_REALTIME` 未设置
- **THEN** `POST /v1/realtime/tickets` 返回 404，客户端继续每 5 秒轮询快照

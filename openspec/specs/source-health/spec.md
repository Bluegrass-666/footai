# source-health Specification

## Purpose
定义来源健康的多维状态、手动刷新与赛程降级，使来源异常时用户看到的是最后确认信息，而不是被编造的新状态。

## Requirements

### Requirement: 健康 MUST 是多维状态

来源健康 MUST 至少记录可达性、及时性、完整性、一致性、许可与配额；整体状态 MUST 为 `unknown/healthy/observing/restricted/stopped` 之一，并由维度与阈值推导。

#### Scenario: 不可达

- **WHEN** 连续 3 次刷新失败
- **THEN** 状态进入 `restricted`，保留最后成功时间，不反复打扰用户

#### Scenario: 许可过期

- **WHEN** 许可状态为过期
- **THEN** 状态进入 `stopped`，停止新查询与写入

### Requirement: 刷新 MUST 可手动执行且不引入守护进程

本轮 MUST 提供 `refresh-schedule.ps1`，支持指定 fixture 来源与 `-DryRun`；MUST NOT 引入后台 daemon、定时轮询或自动重试风暴。真实来源的 ETag/If-Modified-Since 在 I6 验证。

#### Scenario: 试运行

- **WHEN** 使用 `-DryRun`
- **THEN** 输出将发生的变更与健康结果，不写库

### Requirement: 赛程降级 MUST 保留最后确认信息

来源 `observing/restricted/stopped` 时，用户端 MUST 仍能读取最后确认的场次、时间与更新时间；MUST NOT 显示新状态或倒计时；MUST NOT 触发提醒或自动呈现。

#### Scenario: 延迟

- **WHEN** 来源超过可接受窗口未更新
- **THEN** 列表显示"上次确认于…"，保留最后确认时间，不显示实时倒计时

### Requirement: 缓存 MUST 有边界且会失效

缓存 MUST 只保存已确认赛程字段，带来源、版本、更新时间与失效范围；MUST NOT 保存原始响应、用户资料、未发布候选或已删除资料；过期内容 MUST NOT 触发新状态或触达。

#### Scenario: 缓存过期

- **WHEN** 缓存超过失效范围
- **THEN** 读取显示更新时间并要求刷新，不用旧值触发自动行为

### Requirement: 来源异常 MUST NOT 阻断用户控制

无论来源健康如何，安静、仅文字、低动态、暂停与结束本场 MUST 仍可用；来源异常 MUST NOT 成为要求登录、开启声音或保留资料的理由。

#### Scenario: 来源停止

- **WHEN** 来源进入 `stopped`
- **THEN** 用户仍可进入列表、结束本场，控制入口全部可用

# Spec Delta

## ADDED Requirements

### Requirement: 运营清理窗口 MUST 来自配置

运营表（草稿、审计、幂等记录）的保留窗口 MUST 来自 `OPERATOR_RETENTION_DRAFT_DAYS`、`OPERATOR_RETENTION_AUDIT_DAYS`、`OPERATOR_RETENTION_IDEMPOTENCY_DAYS`；清理脚本 MUST NOT 内联天数。未设置时 MUST 取现有缺省（30 / 90 / 7），非法值 MUST 使脚本非零退出。

#### Scenario: 显式设置窗口

- **WHEN** 环境变量设为 `OPERATOR_RETENTION_DRAFT_DAYS=14`
- **THEN** dry-run 报告按 14 天计算待删行数，并打印实际生效值

#### Scenario: 非法取值

- **WHEN** 某个键被设为 `abc` 或 `0`
- **THEN** 脚本非零退出并指出键名，不执行任何删除

#### Scenario: 未设置

- **WHEN** 三个键都未设置
- **THEN** 使用 30 / 90 / 7，并在输出中说明这是缺省值

### Requirement: 用户资料到期 MUST 以读时过滤实现

已到期的资料 MUST 在查询层即不可见、不可调用（如 `expires_at <= now()` 的许可与召回对象）；MUST NOT 依赖清理作业来保证"不可调用"，也 MUST NOT 以"缺少清理作业"为由新增调度。

#### Scenario: 许可过期后不再出现

- **WHEN** 一条授权已过期但尚未被物理删除
- **THEN** 授权列表与召回均不返回它

#### Scenario: 没有清理作业

- **WHEN** 不存在任何定时清理任务
- **THEN** 到期对象仍不可调用，"不可调用"的保证不依赖任务是否运行

# retention-policy Specification

## Purpose

定义保留期限参数的唯一来源、缺省与"未定"语义，使清理任务与资料边界由一处配置决定，而不是由各服务各自硬编码的数字决定。

## Requirements

### Requirement: 保留期限 MUST 只有一个配置来源

每项保留期限 MUST 由 `packages/gokit/config` 暴露的参数决定；业务代码 MUST NOT 内联期限数值。新增一项期限 MUST 先加入该配置，再被消费。

#### Scenario: 业务代码硬编码期限

- **WHEN** 某处代码直接写死"15 分钟"或"7 天"
- **THEN** 该改动在审查阶段被拒绝，要求改为读取配置

#### Scenario: 新增期限

- **WHEN** 需要一个新的保留窗口
- **THEN** 先在配置中增加键名与语义说明，再由消费方读取

### Requirement: 未定义的期限 MUST 表示为"未定"

R4（受限责任窗）与 R5（备份保留）在未配置时 MUST 是显式的"未定"状态；MUST NOT 被解释为"永久保留"，MUST NOT 被填入任何候选天数。

#### Scenario: 未设置 R5

- **WHEN** `RETENTION_R5_BACKUP_DAYS` 未设置
- **THEN** 配置返回"未定"，不返回任何天数

#### Scenario: 未定被当成零

- **WHEN** 消费方把"未定"当作 0 天处理
- **THEN** 视为缺陷：立即清理与永不清理都不是"未定"的正确表达

### Requirement: 参数未定时消费方 MUST 失败关闭

需要某项期限才能完成的任务，在参数未定时 MUST 拒绝执行并报告缺失的键名；MUST NOT 猜测一个默认值继续，MUST NOT 静默跳过清理。

#### Scenario: 清理任务遇到未定参数

- **WHEN** 清理任务需要 R5 而 R5 未定
- **THEN** 任务拒绝启动，报告缺失键名，不删除、不保留"按默认"

#### Scenario: 参数齐备

- **WHEN** 所需期限已配置且合法
- **THEN** 任务按该值执行

### Requirement: 参数变化 MUST 视为资料边界变化

延长任何保留期限、或把 R2 对象改判为更长等级，MUST 走任务契约与决策记录；MUST NOT 作为普通配置调整合入。

#### Scenario: 延长 R1 恢复窗

- **WHEN** 有人把 R1 从 15 分钟改为 60 分钟
- **THEN** 该变更需要任务契约与决策记录，不能只改 `.env`

#### Scenario: 缩短期限

- **WHEN** 期限被缩短
- **THEN** 允许在审查通过后合入，并在提交说明中写明影响范围

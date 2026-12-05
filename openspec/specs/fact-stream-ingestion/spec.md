# fact-stream-ingestion Specification

## Purpose

定义合成事实流如何作为已登记来源，按时间推进并经既有候选确认规则进入事实账本，使演示与评测可复现，同时不为真实来源打开未经准入的写入路径。

## Requirements

### Requirement: 回放来源 MUST 是已登记的合成来源

回放输入 MUST 声明 `source_id` 与 `source_version`；来源 MUST 已登记于 `fact_sources`，且 `synthetic=true`、`state=active`、等级为 S3。未登记、非合成或已停止的来源 MUST 被拒绝，不产生任何账本条目。

#### Scenario: 未登记来源

- **WHEN** 回放脚本声明一个不存在的 `source_id`
- **THEN** 驱动拒绝执行并以非零码退出，账本无新增条目

#### Scenario: 非合成来源

- **WHEN** 脚本声明的来源 `synthetic=false`
- **THEN** 驱动拒绝执行，不写入候选

#### Scenario: 来源已停止

- **WHEN** `demo-replay` 的 `state` 为 `stopped`
- **THEN** 所有写入被拒绝，已写账本与快照保持不变

### Requirement: 回放 MUST 只产出候选并沿用账本确认规则

驱动 MUST 只通过既有候选入口提交，MUST NOT 直接写确认条目或比分。无冲突候选 MAY 自动确认；互斥候选 MUST 建立冲突簇并保持等待；`correct` 与 `retract` MUST 只追加新条目并指向原确认。

#### Scenario: 无冲突进球

- **WHEN** 主队进球候选到达且该槽位无有效确认
- **THEN** 追加确认条目，快照出现对应比分与 `confirmed`

#### Scenario: 互斥候选

- **WHEN** 同一槽位出现与有效确认互斥的候选
- **THEN** 建立冲突簇，候选保持等待，比分不变

#### Scenario: 更正与撤回

- **WHEN** 脚本对已确认进球执行 `correct` 或 `retract`
- **THEN** 追加对应条目，原确认保留，投影结果按新状态收敛

### Requirement: 回放 MUST 按时推进且幂等

驱动 MUST 按脚本中的比赛分钟与倍速推进。同一 `source_version` 与 `event_key` 组成的操作标识重复投递时 MUST 视为同一操作，后续请求 MUST 返回不变结果，MUST NOT 追加条目或跳过快照版本。

#### Scenario: 重复运行

- **WHEN** 用相同 `source_version` 再次运行同一脚本
- **THEN** 全部操作返回 `unchanged`，账本与快照版本不变

#### Scenario: 中断后恢复

- **WHEN** 驱动在脚本中途被终止后重新运行
- **THEN** 已提交条目保留，未提交事件继续按时间推进，不重复确认

### Requirement: 回放脚本 MUST 受槽位与动作白名单约束

脚本 MUST 只使用 `match_stage`、`goal_event`、`match_end`、`card_event`、`substitution`、`referee_decision` 六个槽位与 `upsert`、`correct`、`retract` 三个动作；其他槽位或动作 MUST 被拒绝并记录可解释原因，不进入确认。驱动 MUST NOT 发起任何网络请求。

#### Scenario: 白名单外槽位

- **WHEN** 脚本包含 `lineup_event` 之类未登记的槽位
- **THEN** 追加拒绝条目并记录原因，账本不出现该类型的确认

#### Scenario: 白名单外动作

- **WHEN** 脚本使用未知动作
- **THEN** 追加拒绝条目并记录原因，不执行写入

#### Scenario: 投递新增事件

- **WHEN** 脚本投递黄牌、换人或判罚候选
- **THEN** 按可累加事件规则确认或进入冲突，非进球事件不改变比分

### Requirement: 回放 MUST 只能经受控入口启动且脚本路径由服务端解析

回放 MUST 只能由服务端的管理入口启动。启动请求 MUST 只提供 `match_id` 与可选的
`speed`、`dry_run`；服务端 MUST 自行把 `match_id` 解析到仓库内的固定脚本路径，
MUST NOT 接受调用方提供的路径、命令、环境变量或任意文件。

解析到的脚本 MUST 仍然通过既有的槽位与动作白名单校验；校验失败 MUST 拒绝启动，
MUST NOT 写入任何账本条目。

#### Scenario: 调用方尝试指定路径

- **WHEN** 启动请求在 `match_id` 之外携带路径字段
- **THEN** 该字段被忽略或以 `422` 拒绝
- **AND** 服务端只读取白名单解析出的脚本

#### Scenario: 白名单内场次

- **WHEN** `match_id` 对应仓库内已登记的脚本
- **THEN** 回放按脚本推进，候选仍走既有确认规则
- **AND** 确认、冲突、更正与撤回语义不变

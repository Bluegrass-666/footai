# replay-control Specification

## Purpose

定义「受控启动一场回放」的对外行为：谁可以启动、脚本从哪里来、重复与并发如何表现、
失败时给什么可解释结果。它让演示可以在房间里一键开始，同时不打开任意路径或命令的入口。

## Requirements

### Requirement: 启动回放 MUST 经受控入口与令牌校验

启动回放 MUST 只通过管理入口发起，请求 MUST 携带 `X-Admin-Token`；令牌 MUST 以常量时间
比较。入口 MUST 只在显式开关开启且当前环境受控时注册；未注册时 MUST 一律返回 `404`，
不得暴露端点存在。令牌缺失或错误时 MUST 返回 `401`，且 MUST NOT 启动任何回放。

#### Scenario: 开关关闭时不暴露端点

- **WHEN** `REPLAY_ADMIN_ENABLED` 未设置或为 `false`
- **THEN** 请求 `POST /v1/admin/replays` 返回 `404`
- **AND** 不发生任何账本写入

#### Scenario: 令牌缺失

- **WHEN** 开关为真但请求不带 `X-Admin-Token`
- **THEN** 返回 `401`
- **AND** 不启动回放

### Requirement: 脚本 MUST 由服务端按场次白名单解析

服务端 MUST 按 `match_id` 解析到仓库内固定的脚本路径（`scripts/fixtures/<dir>/events.json`），
MUST NOT 接受调用方提供的路径、命令或任意文件。解析不到脚本时 MUST 返回 `404`；
脚本体校验失败时 MUST 返回 `422`，且 MUST NOT 写入任何账本条目。

#### Scenario: 未知场次

- **WHEN** 请求的 `match_id` 没有对应的脚本
- **THEN** 返回 `404`
- **AND** 账本与快照不变

#### Scenario: 脚本非法

- **WHEN** 脚本缺少必填字段或槽位不在白名单
- **THEN** 返回 `422`，并给出可解释原因
- **AND** 账本与快照不变

### Requirement: 同一场次 MUST 单飞且重复启动不追加操作

同一场次同时只允许一个回放在运行。已有回放在运行时再次启动 MUST 返回
`409 replay_in_progress`，响应体 MUST 带上正在运行的那个 `replay_id`，并 MUST NOT
追加第二份操作；客户端 SHALL 把这一结果视为「已在进行中」。
回放结束后再次启动 MUST 被视为一次新的回放，返回新的 `replay_id`。
全局同时在跑的回放数量有上限（默认 2），超过时 MUST 返回 `409 replay_limit_reached`。

#### Scenario: 运行期内重复启动

- **WHEN** 同一场次的回放正在运行，再次请求启动同一场次
- **THEN** 返回 `409`，并带上运行中的 `replay_id`
- **AND** 账本条目数量不因重复请求增加
- **AND** 运行中的回放不受影响

#### Scenario: 超过并发上限

- **WHEN** 已经在跑的回放数量达到上限，请求启动另一场
- **THEN** 返回 `409 replay_limit_reached`
- **AND** 不启动新的回放

### Requirement: 启动结果 MUST 可观测且不含用户数据

启动成功 MUST 返回 `replay_id`、`match_id` 与 `started_at`。服务端日志 MUST 只记录
`match_id`、`replay_id` 与结果，MUST NOT 记录请求体。该入口 MUST NOT 写入任何用户资料域
或隐私域数据。

启动成功 MUST 额外返回本场的 `speed`（比赛分钟/真实秒）与 `duration_minutes`（本场总分钟），
供客户端展示比赛时钟；这两个字段 MUST 来自脚本本身，MUST NOT 由服务端按下发时的状态推算。

#### Scenario: 成功启动

- **WHEN** 合法请求启动一场有脚本的场次
- **THEN** 返回 `200` 与 `replay_id`
- **AND** 响应同时带 `speed` 与 `duration_minutes`
- **AND** 日志中没有请求体内容

### Requirement: 默认关闭且回退只靠开关

`REPLAY_ADMIN_ENABLED` MUST 默认 `false`。把它关闭 MUST 等同于让端点不存在；关闭时不
需要改代码或回滚数据。

#### Scenario: 一键回退

- **WHEN** 运营把开关改为 `false` 并重启服务
- **THEN** 端点返回 `404`
- **AND** 已完成的回放数据保持有效

### Requirement: 回放前重置 MUST 受开关控制且只作用于本场

`REPLAY_RESET_BEFORE_START` 为真时，启动回放前 MUST 先重置请求里的那一场。重置 MUST 在
单个事务内完成，且 MUST 只触及 `conflict_clusters`、`fact_ledger_entries`、
`match_snapshots` 三张表与该场次的行；随后 MUST 写入一条 `waiting` 快照（version 1、
比分为空），使房间从 0:0 开始。

开关为假时 MUST 与不带重置的行为完全一致；未被请求的场次 MUST NOT 被重置。

#### Scenario: 开关开启时从头播放

- **WHEN** 开关为真，请求启动一场已有账本数据的回放
- **THEN** 该场账本与快照先被清空并重建为 `waiting`
- **AND** 回放从 0:0 开始按脚本推进

#### Scenario: 开关关闭时保持原行为

- **WHEN** 开关为假，请求启动同一场
- **THEN** 不发生任何删除
- **AND** 行为与 `add-replay-admin` 完全一致

#### Scenario: 其它场次不受影响

- **WHEN** 重置 A 场并启动
- **THEN** B 场的账本与快照保持不变

### Requirement: 重置失败 MUST 不启动回放

重置在事务内失败时 MUST 返回 `503 reset_failed`，MUST NOT 启动回放，MUST NOT 留下部分删除
的结果（事务回滚）。

#### Scenario: 数据库不可用

- **WHEN** 重置过程中数据库不可用
- **THEN** 返回 `503 reset_failed`
- **AND** 该场账本与快照保持请求前的状态
- **AND** 没有回放在运行

### Requirement: 并发启动 MUST 不重置第二遍

同一场已有回放在跑时，请求 MUST 先得到 `409 replay_in_progress`，MUST NOT 触发重置；
重置只有在成功占住该场次的运行位之后才执行。

#### Scenario: 运行中重复点击

- **WHEN** 回放正在运行，再次请求启动同一场
- **THEN** 返回 `409 replay_in_progress`
- **AND** 正在运行的账本没有被清空

### Requirement: 回放状态 MUST 可只读查询

系统 MUST 提供本场回放状态的只读查询：是否在跑、已进行的比赛分钟、本场倍速与总分钟。
查询 MUST NOT 改变任何状态，MUST NOT 写库。客户端 MUST 经会话级入口查询；
管理令牌 MUST 留在服务端。

#### Scenario: 有回放在跑

- **WHEN** 本场回放正在运行，客户端查询状态
- **THEN** 返回 `running=true`、`elapsed_minutes`、`speed`、`duration_minutes`

#### Scenario: 没有回放在跑

- **WHEN** 本场没有回放在运行
- **THEN** 返回 `running=false`，其余字段可缺省

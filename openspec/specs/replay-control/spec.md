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

#### Scenario: 成功启动

- **WHEN** 合法请求启动一场有脚本的场次
- **THEN** 返回 `200` 与 `replay_id`
- **AND** 日志中没有请求体内容

### Requirement: 默认关闭且回退只靠开关

`REPLAY_ADMIN_ENABLED` MUST 默认 `false`。把它关闭 MUST 等同于让端点不存在；关闭时不
需要改代码或回滚数据。

#### Scenario: 一键回退

- **WHEN** 运营把开关改为 `false` 并重启服务
- **THEN** 端点返回 `404`
- **AND** 已完成的回放数据保持有效

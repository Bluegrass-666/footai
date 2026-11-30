# operator-console Specification

## Purpose

定义受控运营面如何用具名名册、场次运营状态、草稿与独立复核维护公共赛事事实，并在重复、迟到与越权操作下保持一次且稳定的用户可见影响。

## Requirements

### Requirement: 运营面 MUST 仅在配置名册的本机环境提供

运营操作入口 MUST 仅在 `APP_ENV=local` 且配置了有效运营名册时注册；其他环境或未配置名册时 MUST 返回 404，MUST NOT 暴露端点存在。

#### Scenario: 未配置名册

- **WHEN** 服务未设置 `OPERATOR_ROSTER_FILE`
- **THEN** 运营入口返回 404，服务正常启动，47 的既有 fixture 行为不变

#### Scenario: 非本机环境

- **WHEN** `APP_ENV` 不是 `local`
- **THEN** 运营入口不存在，任何 token 都返回 404

### Requirement: 运营名册 MUST 逐人授权且非法配置拒绝启动

名册 MUST 为每位操作者记录唯一标识、角色集合、场次范围与有效期，且 MUST 只保存 token 哈希；文件缺失、无法解析、含未知角色或空名册时 MUST 拒绝启动并返回退出码 2。

#### Scenario: 名册含未知角色

- **WHEN** 名册中出现未定义的角色名
- **THEN** 进程拒绝启动，退出码 2，不注册任何运营入口

### Requirement: 每个运营操作 MUST 在入口校验授权

系统 MUST 在每次操作时校验 token、有效期、角色、场次范围与对象状态，MUST NOT 只在启动或登录时判断一次；任一不满足 MUST 拒绝且 MUST NOT 产生业务副作用。

#### Scenario: 角色不足

- **WHEN** `fact_editor` 调用复核发布
- **THEN** 返回 403 `not_authorized`，账本与快照不变

#### Scenario: 令牌过期

- **WHEN** 操作者超过 `valid_until` 后调用任一运营入口
- **THEN** 返回 403 `expired`，不写业务数据

#### Scenario: 场次越范围

- **WHEN** 操作者对 `match_scope` 外的场次执行操作
- **THEN** 返回 403 `out_of_scope`

### Requirement: 场次运营状态 MUST 只有四态且收束后阻断新增事实

场次运营状态 MUST 为准备中、运行中、收束中、已关闭之一；进入收束或关闭后 MUST NOT 新建草稿或发布新事实，只允许更正、撤回与放弃草稿；状态转换 MUST 校验预期版本。

#### Scenario: 收束后发布

- **WHEN** 场次处于收束中，复核人提交发布
- **THEN** 返回 409 `match_collected`，不追加确认条目

### Requirement: 草稿 MUST 基于已存在的候选条目

创建草稿 MUST 引用一条已存在的账本候选条目，且该条目的槽位 MUST 在 `match_stage`、`goal_event`、`match_end` 之内；系统 MUST NOT 允许从零录入事实内容。

#### Scenario: 无候选条目

- **WHEN** 创建草稿时引用的条目不存在或不是候选类型
- **THEN** 返回 422 `invalid_source`，不创建草稿

### Requirement: 草稿状态 MUST 只经显式操作转换

草稿 MUST 在草稿、待复核、等待中、已发布、已放弃之间转换；编辑保存、查看与重连 MUST NOT 触发转换；每次转换 MUST 记录操作者、角色、理由类别与修订号。

#### Scenario: 提交不是发布

- **WHEN** 事实编辑提交草稿复核
- **THEN** 草稿进入待复核，快照与公共事件不变

### Requirement: 发布 MUST 同时满足五条门槛

发布 MUST 同时满足：场次运行中且在操作者范围内；来源已登记、启用且为演练来源；目标槽位无 open 冲突；预期快照版本一致；复核人不同于草稿创建人且理由类别必填。任一不满足 MUST 保持等待或退回。

#### Scenario: 冲突未处理

- **WHEN** 目标槽位存在 open 冲突簇
- **THEN** 返回 409 `conflict_open`，草稿保持待复核

#### Scenario: 自审自批

- **WHEN** 草稿创建人尝试复核自己的草稿
- **THEN** 返回 403 `not_authorized`，MUST NOT 发布

### Requirement: 草稿与复核 MUST NOT 产生公共可见结果

草稿、待复核与等待中状态 MUST NOT 改变快照、MUST NOT 发出 `fact.*` 事件、MUST NOT 出现在任何用户可达读取路径。

#### Scenario: 等待中的草稿

- **WHEN** 一条候选被整理为草稿并保持等待
- **THEN** 用户端快照、事件流与角色呈现都不发生变化

### Requirement: 发布 MUST 追加账本确认并复用既有投影

发布 MUST 向账本追加 `confirmed` 条目并关联候选条目与操作者；快照 MUST 由既有投影生成，MUST NOT 由运营面直接写快照。

#### Scenario: 发布第一粒进球

- **WHEN** 复核人发布一条无冲突进球草稿
- **THEN** 账本新增一条确认，快照出现 1:0 与 confirmed，并发出既有 `fact.confirmed`

### Requirement: 重复与迟到操作 MUST 只产生一次用户可见影响

每个变更操作 MUST 要求 `Idempotency-Key`；同键重试 MUST 返回首次结果并标记为已重复；同键不同内容 MUST 返回 409 `idempotency_conflict`；版本陈旧或重连后迟到的请求 MUST 被丢弃。

#### Scenario: 重复发布

- **WHEN** 同一发布请求因重试抵达两次
- **THEN** 只产生一条事实版本与一次下游事件

#### Scenario: 并发编辑

- **WHEN** 两位编辑基于同一修订号提交草稿
- **THEN** 后提交者收到 409 `stale_revision`，不覆盖

### Requirement: 更正与撤回 MUST 经运营入口且保持关系

更正与撤回 MUST 只能作用于当前有效的确认事实，MUST 追加 `corrected` 或 `retracted` 条目并关联目标；撤回后旧值 MUST NOT 出现在快照、回放或事件重放中；同一目标 MUST 最多一条更正与一条撤回。

#### Scenario: 撤回已发布进球

- **WHEN** 复核人撤回一粒已确认进球
- **THEN** 回放后比分回退，旧值不再出现在任何读取路径

### Requirement: 审计 MUST 只记录最小责任线索

审计 MUST 记录操作标识与类型、操作者、角色、场次、对象与版本、理由类别、影响范围、结果与操作键；MUST NOT 记录用户资料、候选原文或用于评价个人的聚合。

#### Scenario: 复核一次更正

- **WHEN** 复核人查询某场次时间窗内的审计
- **THEN** 能重建谁在何时因何更正了哪一条事实，且不包含用户内容

### Requirement: 运营数据 MUST 按保留等级失效

草稿 MUST 在场次关闭后 30 天内失效，审计 MUST 在 90 天内失效，幂等记录 MUST 在 7 天后失效；过期数据 MUST NOT 被当作有效状态读取。

#### Scenario: 幂等窗口过期

- **WHEN** 同一操作键在 7 天后再次提交
- **THEN** 视为新请求，不返回旧的首次结果

### Requirement: 配置名册 MUST 切换到运营模式

配置有效名册后，候选 MUST 经草稿与独立复核才能确认，自动确认路径 MUST 关闭，旧 `X-Admin-Token` 在管理端点 MUST 失效；未配置名册时 MUST 保持 47 的 fixture 行为。同一进程 MUST NOT 混用两种模式。

#### Scenario: 名册模式下自动确认

- **WHEN** 名册已配置，无冲突候选经 `apply-candidate.ps1` 提交
- **THEN** 只创建候选，不追加确认，用户端快照不变

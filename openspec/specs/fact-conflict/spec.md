# fact-conflict Specification

## Purpose

定义冲突簇、默认等待与本地人工裁决，使互斥信息不会静默变成结论，也不会被自动投票或来源等级掩盖。

## Requirements

### Requirement: 互斥候选 MUST 形成冲突簇

同一槽位的互斥候选或候选与有效确认冲突时，系统 MUST 建立 `conflict_clusters` 记录并引用成员；状态 MUST 为 `waiting`；MUST NOT 追加确认。

#### Scenario: 两来源不同比分

- **WHEN** 两个已登记来源给出互斥进球
- **THEN** 建立冲突簇，槽位冻结，快照保持最后确认比分

### Requirement: 冲突时用户端 MUST 只看到等待

存在 open 冲突簇时，快照 `completeness` MUST 为 `conflicted`，`note` MUST 说明"确认中"；MUST NOT 显示互斥候选的数字、来源或成员。

#### Scenario: 冲突快照

- **WHEN** 用户读取冲突中的场次
- **THEN** 比分保持最后确认值，状态为确认中，不含候选内容

### Requirement: 裁决 MUST 受本地权限与幂等约束

裁决端点 MUST 仅在 `APP_ENV=local` 注册。未配置运营名册时 MUST 要求 `X-Admin-Token` 与 `LEDGER_ADMIN_TOKEN` 一致；配置运营名册时 MUST 改用运营 token，且操作者 MUST 具备 `publish_reviewer` 角色，`X-Admin-Token` MUST 失效；不满足时 MUST 返回 404。每个裁决 MUST 带幂等键并追加 `decision` 条目与最小审计。

#### Scenario: 无权限

- **WHEN** 非 local 环境或错误 token 调用裁决
- **THEN** 返回 404，不产生条目

#### Scenario: 并发裁决

- **WHEN** 两个裁决同时提交
- **THEN** 只有一个生效，另一个收到 409，用户端只有一个连续状态

#### Scenario: 名册模式下旧令牌失效

- **WHEN** 已配置运营名册，请求只携带 `X-Admin-Token`
- **THEN** 返回 404，不产生裁决条目

### Requirement: 冲突 MUST NOT 自动按票数或等级裁决

系统 MUST NOT 以来源数量、到达时间或来源等级自动选出一方；接受、拒绝与继续等待 MUST 是显式裁决结果。

#### Scenario: 多数来源一致

- **WHEN** 两个同源转载来源与一个独立来源冲突
- **THEN** 仍进入等待，不按 2:1 自动确认

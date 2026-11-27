# Proposal

## Why

D5–D7 把已经跑通的运行路径变成可引用、可放行的东西：D5 冻结接口契约与错误语义，D6 收住共享显示与新设备恢复这两处最容易泄露资料的边界，D7 用一次命令证明九情境与回归真实成立。这些行为已经在工作区实现并通过阶段门禁，但规格层没有对应 capability，后续章节只能引用施工设计文档，无法用规格约束实现或回归。

## What Changes

- **契约 1.1.0**：OpenAPI 覆盖 D1–D6 路径；登记 `X-Watch-Session`、`Idempotency-Key`、八个能力开关与关键错误码；`check-contracts.ps1` 以文本级断言检查版本、路径、请求头、错误码（17 项）。
- **共享显示投影**：共享显示下会话响应只返回白名单字段（控制、期限、环境），不含 `subject_kind`、`last_seen_at`、开始/结束时间；偏好、主体、观察、共同记录仍整体 403；客户端增加共享显示开关。
- **新设备恢复（stub）**：个人设备生成一次性恢复码；新设备以访客身份 start，确认前不返回显示名或主体标识；确认后会话挂到同一主体，两端资料一致、删除互相传播；两个身份开关默认关闭。
- **放行门禁**：`acceptance.ps1 -Stage D7` 一次运行 9 个场景脚本、S5 评估回归、契约/红线/词汇检查、D1–D6 交接与 DEC 完整性；报告与交接区分"技术门禁通过"与"流程放行未完成"。
- 不修改既有 `domain-glossary`、`stage-acceptance`、`safe-defaults` 的需求；无破坏性契约变更。

## Capabilities

### New Capabilities

- `api-contract`: 契约版本、请求头、幂等与版本冲突、面向用户影响的错误分类。
- `shared-display`: 共享显示的白名单投影与私人资源拒绝，保证大屏最小披露。
- `identity-recovery`: 一次性恢复码、两段式确认、确认前不预览、跨设备资料连续性。
- `release-gate`: 九情境与回归的一次性复现、证据映射与放行结论的边界。

### Modified Capabilities

- 无。

## Impact

- 工作区：`packages/contracts/openapi`、`packages/gokit/buildinfo`、`services/gateway`、`infrastructure/database/migrations/0009`、`apps/companion_client`（共享开关）、`scripts/` 与 `docs/handover`。
- 运行时：新增恢复路由，仅在 `FEATURE_STABLE_IDENTITY` 与 `FEATURE_IDENTITY_RECOVERY` 同时为 true 时注册；默认仍关闭。
- 数据：新增恢复码与恢复挑战两张表；不写入真实用户内容。
- 用户可见影响：共享显示开关；恢复能力在开关打开后才可用。

# Proposal

## Why

D1 只固定了词汇与验收入口；D2–D4 才让"访客本场"成为可用且有边界的运行路径：会话有期限、能暂停、资料只在用户主动建立身份后才存在、用户观察绝不污染公共事实。这三段已经按施工设计实现并通过阶段门禁，但行为尚未进入 OpenSpec 的规格层。D5 要收口接口合同、D6 要做共享投影与恢复，都必须先能引用这些 capability，否则后续变更只能引用施工设计文档，无法用规格约束实现。

## What Changes

- **会话生命周期**：访客会话有绝对期限（6 小时）与空闲超时（30 分钟）；到期结算为 `ended/expired` 且不可复活；新增暂停/恢复（幂等）；设备环境（个人/共享显示）作为会话属性。
- **身份与资料**：单一 `subjects` 表（`guest`/`verified`）；身份确认走 stub 一次性码；访客无任何持久资料；偏好/提醒/共同记录只能挂在 verified 主体；高影响写操作要求 `Idempotency-Key`；删除先立墓碑；注销身份删除主体与资料并留墓碑。
- **观察隔离**：`user_observations` 只属于会话；观察不改变快照、不出现在公开接口；快照只从 `confirmed/corrected` 事件投影，内部五值对外投影为四值。
- **边界执行**：私人资料接口要求 `X-Watch-Session`；共享显示下服务端直接 403；`FEATURE_STABLE_IDENTITY`/`FEATURE_IDENTITY_RECOVERY` 默认关闭，关闭时身份路径不可达。
- 新增迁移 `0006`–`0008`、网关与 facts 的读取/投影代码、客户端资料页、两个 D2/D3/D4 场景脚本。
- 不修改既有 `domain-glossary`、`stage-acceptance`、`safe-defaults` 的需求。

## Capabilities

### New Capabilities

- `session-lifecycle`: 访客会话的期限、到期结算、暂停/恢复与设备环境，保证"结束/到期优先于迟到动作"。
- `identity-profile`: 用户主动建立的可管理身份、资料对象的保存/暂停/删除、幂等与注销边界。
- `observation-isolation`: 用户观察只服务本场，公共快照只能由已确认事实推导。

### Modified Capabilities

- 无。既有三个 capability 的行为不变。

## Impact

- 工作区：`services/gateway`（会话、身份、资料、观察入口）、`services/facts`（投影合同）、`infrastructure/database/migrations/0006–0008`、`apps/companion_client`（保留时刻、暂停、资料页）。
- 产品文档：`45-...-施工设计.md` 的 §7/附录已随实现记录；不改 45 号正文。
- 运行时：新增两个 `FEATURE_*`，首轮均为 `false`；无真实身份提供方、无外部凭据。
- 数据：新增三张迁移与若干表；演示数据仍只用 `demo-001` 与测试字符串。

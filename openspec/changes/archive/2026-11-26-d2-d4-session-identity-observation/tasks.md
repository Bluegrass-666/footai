# Tasks

> 状态说明：D2–D4 已在工作区实现并通过阶段门禁，但尚未提交、未打标签。实现与验证项按当前事实勾选；签字、提交与标签仍待完成。

## 1. D2 会话生命周期

- [x] 1.1 迁移 `0006`：`expires_at`、`last_seen_at`、`display_mode`、`visibility_profile`、`ended_reason`；状态加 `paused`；回填旧会话
- [x] 1.2 gateway 到期结算：空闲 30 分钟或绝对 6 小时 → `ended/expired`；读取时刷新活动时间
- [x] 1.3 暂停/恢复接口（幂等，不递增控制版本）
- [x] 1.4 设备环境接口；共享可见只在共享显示下成立
- [x] 1.5 客户端显示保留时刻、暂停横幅与继续入口、到期文案
- [x] 1.6 `scenario-guest-session.ps1`（21 项）通过

## 2. D3 身份与资料

- [x] 2.1 迁移 `0007`：`subjects`、`identity_challenges`、`preferences`、`reminders`、`shared_records`、`authorization_grants`、`idempotency_keys`；墓碑类型扩展
- [x] 2.2 访客主体随会话创建；stub 确认后原地升级
- [x] 2.3 资料 CRUD、暂停/恢复、删除先写墓碑
- [x] 2.4 幂等键（24h）与响应重放；同键异体 409
- [x] 2.5 私人接口要求 `X-Watch-Session`；共享显示 403；flag 关闭时路由不注册
- [x] 2.6 注销身份：墓碑 → 删资料 → 删主体；会话仍可访客继续
- [x] 2.7 客户端资料页：访客引导、演示确认、保存/删除、注销
- [x] 2.8 `scenario-preference-save.ps1`（25 项）与 `scenario-deletion.ps1`（17 项）通过

## 3. D4 观察隔离与投影

- [x] 3.1 迁移 `0008`：`user_observations` 只关联会话与场次
- [x] 3.2 gateway 观察 POST/GET；共享显示、结束后、跨会话均拒绝
- [x] 3.3 facts 投影包：内部五值→线上四值；只从 confirmed/corrected 推导比分
- [x] 3.4 六个投影单元测试通过
- [x] 3.5 `scenario-observation-isolation.ps1`（12 项）与 `scenario-fact-correction.ps1`（9 项）通过

## 4. 证据与交接

- [x] 4.1 迁移 `0006`–`0008` 已应用到本地数据库
- [x] 4.2 `acceptance.ps1 -Stage D2/D3/D4` 全部通过
- [x] 4.3 `docs/handover/D2.md`、`D3.md`、`D4.md` 写清范围、证据、缺口与签字栏
- [x] 4.4 施工设计 §7/附录 A.1–A.3 已记录实际接口、错误码与 DDL
- [x] 4.5 `flutter analyze` / `flutter test` / `flutter build web` 通过

## 5. 复核、提交与标签

> 2026-11-26 用户确认：原"按阶段提交"因 D2–D6 共用同一批文件而不可分离，改为**单提交 + 单标签**；签字由该确认记录。

- [x] 5.1 产品负责人核对 D2–D4（及随提交的 D1/D5/D6）用户可见影响并签字：用户确认（2026-11-26）
- [x] 5.2 技术负责人核对契约、迁移与场景证据并签字：用户确认（2026-11-26）
- [x] 5.3 将 D1–D6 当前工作树作为单个可审阅提交
- [x] 5.4 创建标签 `d1-d6-domain-foundation`

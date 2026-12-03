# Tasks

## 1. 契约与迁移

- [x] 1.1 契约增加会话控制 `allow_proactive`、投递动作 `copy`、只读会话状态端点；`info.version` 升到 2.6.0；运行 `pwsh scripts/check-contracts.ps1` 通过。
- [x] 1.2 新增 `infrastructure/database/migrations/0030_proactive_consent.sql`：会话控制加 `allow_proactive` 布尔列（默认 false），投递动作加可空 `copy` 文本列；保留八项元数据头与登记行；连续执行两遍验证幂等。

## 2. Gateway

- [x] 2.1 `PATCH /controls` 接受并校验 `allow_proactive`，写入时推进控制版本；会话读取与共享视图按白名单返回。
- [x] 2.2 新增只读会话状态端点（不刷新 `last_seen`），返回 state、control_version、last_seen_at 与授权；测试断言多次读取不改变 last_seen。

## 3. Director

- [x] 3.1 投递列表读取时登记本场（session→match/control/last_seen）；watcher 每 ≤5 秒读取 facts 会话快照并记录版本与比分。
- [x] 3.2 检测新确认进球并判定：授权、暂停、安静/低动态、结束/暂停、冲突/待确认、不可见、共享显示；仅文字不阻止纯文字提醒；资格为 deliver 才入队。
- [x] 3.3 配额与冷却：每场 ≤2 条、间隔 ≥90 秒、`last_seen_at` 30 秒内不投；同一个 `fact_version` 只投一次（含重启后按投递表去重）。
- [x] 3.4 模板文案集中登记；入队时写 `copy`，intent=key_fact，过期 60 秒；关闭授权或控制推进时取消未送达动作。
- [x] 3.5 单元测试覆盖：未授权、安静、配额、冷却、待确认、重复版本、取消。

## 4. 客户端

- [x] 4.1 进入前确认页增加「允许关键节点提醒」开关（默认关）；房间内提供一键关闭。
- [x] 4.2 每 ≤5 秒轮询 `GET /deliveries`，按 `action_id` 去重展示 `copy` 一次；不触发声音与强动作；重连不补播。
- [x] 4.3 关闭开关立即隐藏未读提醒并停止展示；共享显示不出现开关与提醒。
- [x] 4.4 运行 `flutter analyze` 与 `flutter test`，既有结束、收束、时间线与键盘测试通过。

## 5. 验收

- [x] 5.1 走 P1/P2：授权后进球确认收到一条模板；未授权不收。
- [x] 5.2 走 P3–P5：安静/低动态、配额、用户刚说话均抑制；仅文字不抑制。
- [x] 5.3 走 P6–P9：待确认、重复/重连、结束/暂停、共享显示均不主动。
- [x] 5.4 走 P10：一键关闭立即取消排队；记录抑制原因。

## 6. 交付

- [x] 6.1 在 `docs/handover/` 记录变更摘要、文件清单、命令结果、单实例限制、开关状态与回退步骤。

## Workflow follow-up

- 按项目评审要求审阅后归档 change。
- 归档后核对主 spec 与 eligibility delta 已合并。

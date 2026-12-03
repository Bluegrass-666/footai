# Tasks

## 1. 契约与迁移

- [x] 1.1 在 `packages/contracts/openapi/openapi.yaml` 扩展 timeline 事件的 `kind/detail` 与 companion-snapshot 的 `recent_events` schema，`info.version` 升到 2.3.0；运行 `pwsh scripts/check-contracts.ps1` 通过。
- [x] 1.2 在 `packages/contracts/README.md` 版本表新增 2.3.0 行；同步 `packages/gokit/buildinfo/buildinfo.go` 并确认 `/version` 与契约一致。
- [x] 1.3 新增 `infrastructure/database/migrations/0028_event_slots.sql`：放宽 `fact_ledger_entries` 与 `conflict_clusters` 的槽位 CHECK 到六类，保留八项元数据头与登记行；连续执行两遍验证幂等，并验证旧槽位仍可用、未登记槽位仍被拒绝。

## 2. 账本与事件语义

- [x] 2.1 在 `services/facts/internal/ledger` 新增三个槽位常量、载荷结构与校验（枚举、分钟范围、非空 `event_key`）；单元测试覆盖非法牌色、非法判罚类型、越界分钟与空键。
- [x] 2.2 在 `services/facts/internal/store` 区分可累加槽位与状态槽位：可累加仅在同 `event_key` 内容矛盾时建簇，状态槽位保持互斥；测试覆盖两张牌并存、同键重复不变、同键矛盾进冲突。
- [x] 2.3 验证非进球事件不改变比分：确认黄牌、换人、判罚后快照比分不变；测试断言。

## 3. 快照与时间线

- [x] 3.1 为 companion-snapshot 增加有界 `recent_events`（仅 confirmed/corrected，按分钟倒序，最多 20 条）；测试覆盖截断、排除撤回与待确认。
- [x] 3.2 时间线为新增槽位返回 `kind`（card/substitution/decision）与最小 `detail`；测试覆盖黄牌、换人、判罚与撤回后的详情。
- [x] 3.3 运行 `pwsh scripts/check-contracts.ps1` 与 facts 包测试，确认既有响应字段未变。

## 4. 回放支持

- [x] 4.1 `internal/replay` 白名单增加三类槽位，稳定键取 `event_key`；单元测试覆盖新增槽位、未登记槽位仍被拒绝。
- [x] 4.2 新增合成回放 fixture（黄牌、换人、点球、撤回），在隔离测试库执行 E1/E2/E3/E5/E6/E7；记录命令与结果。

## 5. Companion 读取与门禁

- [x] 5.1 `factsclient` 解析 `recent_events`，提示词要求只引用列表事件；`factGate` 允许六类槽位、继续拦截待确认槽位；单元测试覆盖允许与拦截两路。
- [x] 5.2 在隔离环境提一个「谁被换下」类问题，断言回答只引用已确认事件；若无法起完整 companion，记录限制并保留快照断言。

## 6. 客户端

- [x] 6.1 `timeline_models.dart` 增加 card/substitution/decision 文案与详情展示，未知 kind 仍中性降级；widget 测试覆盖三类事件与详情缺失。
- [x] 6.2 运行 `flutter analyze` 与 `flutter test`，确认既有时间线、键盘与房间测试全部通过。

## 7. 验收与交付

- [x] 7.1 在隔离测试库走 E1–E10：牌/换人/判罚显示、两张牌并存、幂等、冲突、撤回、问答、旧客户端、回放；记录证据。
- [x] 7.2 在 `docs/handover/` 记录变更摘要、文件清单、命令结果、风险与回退步骤（含约束收窄需另立迁移）。

## Workflow follow-up

- 按项目评审要求审阅后归档 change。
- 归档后核对主 spec 中重命名/新增需求已正确合并。

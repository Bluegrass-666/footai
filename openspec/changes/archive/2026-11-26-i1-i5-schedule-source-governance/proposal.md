# Proposal

## Why

46 号章的施工设计已经确认：用户首先需要知道"今天有什么比赛、几点开始、时间是否可靠"，而当前 facts 服务只有 `demo-001` 的只读演示快照，没有任何来源登记、赛程模型或来源健康。直接接商业供应商会把许可、配额、映射与延迟风险一起带进首轮；46 原文又把候选、冲突簇与快照写进来，与 47 章重复。

因此先把 46 收成一条可验证的静态链路：来源治理 → 标准化赛程 → 来源健康 → 用户端最小展示。动态候选、冲突调和与快照投影留给 47。

## What Changes

- 新增迁移 `0010`：`fact_sources`、`fact_source_refs`、`schedule_changes`、`source_health`；`matches` 增加原定/当前时间、时区、`time_status`、来源与质量字段，状态枚举扩为含 `cancelled/interrupted`。
- 扩展 `facts` 服务：fixture 适配器、标准化与 upsert、来源映射、改期审计、健康状态机。
- 新增 `scripts/refresh-schedule.ps1`（手动刷新，支持 `-DryRun`）与六个场景脚本。
- 用户端复用比赛列表：本地时间、状态、最后更新时间、"时间待确认"。
- 不实现：动态候选、冲突簇、快照写入、真实供应商、提醒触达、I6 公开静态源。
- 不修改既有 capability 的需求。

## Capabilities

### New Capabilities

- `source-registry`: 来源登记、许可范围、S 等级、复核与供应商隔离。
- `schedule-model`: 场次/赛程标识、三时间模型、状态与改期审计、未知映射。
- `source-health`: 来源健康维度与状态机、手动刷新、赛程降级与缓存边界。
- `schedule-visibility`: 用户端赛程列表的时间、状态、更新时间与待确认表达。

### Modified Capabilities

- 无。

## Impact

- 工作区：`services/facts`（`internal/ingest`、store、只读接口）、`infrastructure/database/migrations/0010`、`infrastructure/fixtures/sources/`、`apps/companion_client/lib/main.dart`、`scripts/`、`docs/`。
- 数据：四张新表与 `matches` 增列；fixture 全部合成，带 `demo-`/`测试` 前缀。
- 运行时：无外部网络调用；无真实供应商；不新增 `FEATURE_*` 开关。
- 用户可见：比赛列表增加时间与更新时间；无新页面、无倒计时、无预约。

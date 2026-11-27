# Tasks

> 状态说明：I1–I5 已实现、验收并打标签（`i5-release`，钉在 `493270f`），本变更可归档。

## 0. 规划与决策

- [x] 0.1 写 `46-赛事数据接入、赛程与来源管理-施工设计.md`
- [x] 0.2 写 `DEC-0005-sources-static-first.md` 并加入账本索引
- [x] 0.3 术语三处同步：附录A、`CONTEXT.md`、`glossary.md`

## 1. I1 来源治理与赛程模型

- [x] 1.1 迁移 `0010`：`fact_sources`、`fact_source_refs`、`schedule_changes`、`source_health`
- [x] 1.2 `matches` 增列：原定/当前时间、时区、原始字符串、`time_status`、来源、版本、质量标签；状态枚举扩展
- [x] 1.3 写入 fixture 来源种子（S1、synthetic、许可范围内部演练）
- [x] 1.4 facts store 读取新字段，保留 `kickoff_at` 兼容
- [x] 1.5 验证迁移在空库与已有库均可重复执行

## 2. I2 fixture 适配器与静态写入

- [x] 2.1 新增 `services/facts/internal/ingest`：适配器接口与 fixture 读取
- [x] 2.2 标准化赛事/球队/场次；未知映射保持 unknown 并记录
- [x] 2.3 直接 upsert `matches`，写 `fact_source_refs` 与 `schedule_changes`
- [x] 2.4 幂等：同来源同版本重复刷新不产生重复行
- [x] 2.5 `scripts/refresh-schedule.ps1 -Source fixture [-DryRun]`
- [x] 2.6 `scenario-timezone-change.ps1`、`scenario-fixture-postponed.ps1`

## 3. I3 来源健康、刷新与降级

- [x] 3.1 健康维度与状态机（unknown/healthy/observing/restricted/stopped）
- [x] 3.2 阈值：连续 3 次失败、>6h、缺时间/时区、许可过期
- [x] 3.3 赛程降级 D0–D2：最后确认信息 + 更新时间，不触发新状态
- [x] 3.4 缓存边界与失效；过期不触发触达
- [x] 3.5 `scenario-source-lag.ps1`、`scenario-source-permission-stop.ps1`、`scenario-cache-expiry.ps1`

## 4. I4 用户端最小展示

- [x] 4.1 `MatchInfo` 增字段：`kickoff_current`、`time_status`、`updated_at`
- [x] 4.2 列表显示本地时间、状态、最后更新、"时间待确认"
- [x] 4.3 改期后显示新时间；来源受限显示"上次确认于…"
- [x] 4.4 组件测试 + `scenario-user-visibility.ps1`；analyze/test/build

## 5. I5 放行

- [x] 5.1 `acceptance.ps1` 增加 I1–I5 阶段并运行全量
- [x] 5.2 写 `docs/handover/I1.md` … `I5.md`
- [x] 5.3 反向演练五项有结论
- [x] 5.4 交接写明未做项：候选、冲突、快照、提醒、I6
- [x] 5.5 打标签 `i5-release`（钉 `493270f`，含 stale-refs 修复）；I1–I5 为单一提交，按 D1–D6 先例合并为一个标签

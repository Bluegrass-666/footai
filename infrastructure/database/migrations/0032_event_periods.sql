-- 0032_event_periods.sql —— 事实槽位增加比赛阶段事件（中场休息、补时）
-- @domain:        比赛事实域
-- @retention:     R3（事实治理：与进球同域，不含用户资料）
-- @purpose:       让时间线与主动提醒能表达「进入中场休息」「进入补时阶段」，
--                 同时不把可累加事件塞进互斥的 match_stage
-- @data-impact:   app.fact_ledger_entries 与 app.conflict_clusters 的槽位 CHECK 放宽为七类
-- @compat:        只放宽枚举：既有槽位与全部历史行仍合法
-- @rollback:      回退代码后 period_event 行保留但无人读取；收窄约束需另立迁移
-- @deletion:      随场次删除级联；不新增用户资料类别
-- @verify:        check-migrations.ps1；连续执行两遍；旧槽位仍可写、未登记槽位仍被拒绝

BEGIN;

ALTER TABLE app.fact_ledger_entries
    DROP CONSTRAINT IF EXISTS fact_ledger_entries_slot_check;

ALTER TABLE app.fact_ledger_entries
    ADD CONSTRAINT fact_ledger_entries_slot_check CHECK (slot IN (
        'match_stage', 'goal_event', 'match_end',
        'card_event', 'substitution', 'referee_decision',
        'period_event'
    ));

ALTER TABLE app.conflict_clusters
    DROP CONSTRAINT IF EXISTS conflict_clusters_slot_check;

ALTER TABLE app.conflict_clusters
    ADD CONSTRAINT conflict_clusters_slot_check CHECK (slot IN (
        'match_stage', 'goal_event', 'match_end',
        'card_event', 'substitution', 'referee_decision',
        'period_event'
    ));

INSERT INTO app.schema_migrations (version, description)
VALUES ('0032', 'period events: half-time and stoppage-time slots')
ON CONFLICT (version) DO NOTHING;

COMMIT;

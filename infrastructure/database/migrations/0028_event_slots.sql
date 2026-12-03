-- 0028_event_slots.sql —— 事实槽位扩展到红黄牌、换人与裁判判罚
-- @domain:        比赛事实域
-- @retention:     R3（事实治理：账本事件与进球同域，不含用户资料）
-- @purpose:       让时间线与问答能表达黄/红牌、换人和点球/VAR 判罚，而不把它们塞进三个旧槽位
-- @data-impact:   app.fact_ledger_entries 与 app.conflict_clusters 的槽位 CHECK 放宽为六类；不改列、不改行
-- @compat:        只放宽枚举：既有三类槽位与全部历史行仍合法；旧代码写入不受影响
-- @rollback:      回退代码后新槽位行保留但无人读取；收窄约束需另立迁移并确认无新槽位数据
-- @deletion:      随场次删除级联；不新增用户资料类别
-- @verify:        check-migrations.ps1；连续执行两遍；旧槽位仍可写、未登记槽位仍被拒绝

BEGIN;

ALTER TABLE app.fact_ledger_entries
    DROP CONSTRAINT IF EXISTS fact_ledger_entries_slot_check;

ALTER TABLE app.fact_ledger_entries
    ADD CONSTRAINT fact_ledger_entries_slot_check CHECK (slot IN (
        'match_stage', 'goal_event', 'match_end',
        'card_event', 'substitution', 'referee_decision'
    ));

ALTER TABLE app.conflict_clusters
    DROP CONSTRAINT IF EXISTS conflict_clusters_slot_check;

ALTER TABLE app.conflict_clusters
    ADD CONSTRAINT conflict_clusters_slot_check CHECK (slot IN (
        'match_stage', 'goal_event', 'match_end',
        'card_event', 'substitution', 'referee_decision'
    ));

INSERT INTO app.schema_migrations (version, description)
VALUES ('0028', 'f-events: extend fact slots to cards, substitutions, referee decisions')
ON CONFLICT (version) DO NOTHING;

COMMIT;

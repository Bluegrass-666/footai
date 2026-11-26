-- 0011_fact_ledger.sql —— F1：只追加事实账本、冲突簇与快照完整性
--
-- 对应 47 号 §2/§4/§5 与施工设计 §4–§7：
--   · 账本只追加；状态由后续条目推导
--   · 事实槽位 match_stage / goal_event / match_end；比分不设写入槽位
--   · 冲突簇默认等待，成员引用账本条目
--   · 快照带账本位置与完整性状态

BEGIN;

CREATE TABLE IF NOT EXISTS app.fact_ledger_entries (
    entry_id         text PRIMARY KEY,
    match_id         text NOT NULL REFERENCES app.matches(match_id) ON DELETE CASCADE,
    position         bigint NOT NULL CHECK (position > 0),
    entry_type       text NOT NULL CHECK (entry_type IN
        ('candidate', 'confirmed', 'rejected', 'corrected', 'retracted', 'decision')),
    slot             text NOT NULL CHECK (slot IN
        ('match_stage', 'goal_event', 'match_end')),
    payload          jsonb NOT NULL DEFAULT '{}'::jsonb,
    source_id        text NULL REFERENCES app.fact_sources(source_id),
    source_version   text NULL,
    operation_id     text NOT NULL UNIQUE,
    related_entry_id text NULL REFERENCES app.fact_ledger_entries(entry_id),
    actor            text NOT NULL,
    reason           text NULL,
    created_at       timestamptz NOT NULL DEFAULT now(),
    UNIQUE (match_id, position)
);

CREATE INDEX IF NOT EXISTS fact_ledger_match_idx
    ON app.fact_ledger_entries (match_id, position);

COMMENT ON TABLE app.fact_ledger_entries IS
    '只追加事实账本；状态由后续条目推导，不更新旧行';

CREATE TABLE IF NOT EXISTS app.conflict_clusters (
    cluster_id  text PRIMARY KEY,
    match_id    text NOT NULL REFERENCES app.matches(match_id) ON DELETE CASCADE,
    slot        text NOT NULL CHECK (slot IN ('match_stage', 'goal_event', 'match_end')),
    status      text NOT NULL CHECK (status IN ('collecting', 'waiting', 'resolved', 'abandoned')),
    strategy    text NOT NULL DEFAULT 'wait' CHECK (strategy IN ('wait', 'manual')),
    created_at  timestamptz NOT NULL DEFAULT now(),
    updated_at  timestamptz NOT NULL DEFAULT now(),
    resolved_at timestamptz NULL
);

CREATE INDEX IF NOT EXISTS conflict_clusters_open_idx
    ON app.conflict_clusters (match_id, slot) WHERE status IN ('collecting', 'waiting');

CREATE TABLE IF NOT EXISTS app.conflict_members (
    cluster_id text NOT NULL REFERENCES app.conflict_clusters(cluster_id) ON DELETE CASCADE,
    entry_id   text NOT NULL REFERENCES app.fact_ledger_entries(entry_id) ON DELETE CASCADE,
    role       text NOT NULL CHECK (role IN ('candidate', 'confirmed')),
    PRIMARY KEY (cluster_id, entry_id)
);

COMMENT ON TABLE app.conflict_clusters IS
    '同一槽位互斥候选与裁决上下文；默认等待';
COMMENT ON TABLE app.conflict_members IS
    '冲突簇成员引用账本条目，不复制来源内容';

ALTER TABLE app.match_snapshots
    ADD COLUMN IF NOT EXISTS ledger_position bigint NOT NULL DEFAULT 0,
    ADD COLUMN IF NOT EXISTS completeness text NOT NULL DEFAULT 'waiting'
        CHECK (completeness IN ('confirmed', 'waiting', 'conflicted', 'corrected', 'retracted')),
    ADD COLUMN IF NOT EXISTS note text NULL;

COMMENT ON COLUMN app.match_snapshots.completeness IS
    '用户端可读的完整性状态，不是角色情绪';
COMMENT ON COLUMN app.match_snapshots.ledger_position IS
    '生成该快照的账本位置；旧版本不得覆盖新版本';

INSERT INTO app.schema_migrations (version, description)
VALUES ('0011', 'f1: fact ledger, conflict clusters, snapshot completeness')
ON CONFLICT (version) DO NOTHING;

-- 合成的 S3 事件来源：仅本机演练，不接任何真实供应商
INSERT INTO app.fact_sources
    (source_id, name, legal_entity, tier, license_scope, allowed_data, coverage,
     update_method, synthetic, state)
VALUES
    ('demo-events', '测试事件源', '内部演练', 'S3', 'internal-drill-only',
     '{"events": true, "schedule": false, "media": false}'::jsonb,
     '{"competitions": ["comp-demo-league"]}'::jsonb, 'fixture', true, 'active'),
    ('demo-events-alt', '测试事件源（对照）', '内部演练', 'S3', 'internal-drill-only',
     '{"events": true, "schedule": false, "media": false}'::jsonb,
     '{"competitions": ["comp-demo-league"]}'::jsonb, 'fixture', true, 'active')
ON CONFLICT (source_id) DO NOTHING;

INSERT INTO app.source_health (source_id, state)
VALUES ('demo-events', 'healthy'), ('demo-events-alt', 'healthy')
ON CONFLICT (source_id) DO NOTHING;

COMMIT;

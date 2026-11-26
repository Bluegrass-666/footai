-- 0010_sources_and_schedule.sql —— I1：来源登记、映射、改期审计与健康
--
-- 对应 46 号 §2/§3/§5 与施工设计 §4–§7：
--   · 来源先登记再使用；S1 静态赛程是本轮唯一允许的等级
--   · 场次使用内部标识；外部 ID 只进 fact_source_refs
--   · 原定时间、当前计划、时区与可靠性分开存
--   · 改期/取消写审计行；旧时间只作历史
--   · 来源健康是多维状态，不是单一在线/离线
--
-- 首轮只写入合成来源 demo-fixture，不接任何真实供应商。

BEGIN;

CREATE TABLE IF NOT EXISTS app.fact_sources (
    source_id     text PRIMARY KEY,
    name          text NOT NULL,
    legal_entity  text NOT NULL,
    tier          text NOT NULL CHECK (tier IN ('S0', 'S1', 'S2', 'S3', 'S4')),
    license_scope text NOT NULL,
    allowed_data  jsonb NOT NULL DEFAULT '{}'::jsonb,
    coverage      jsonb NOT NULL DEFAULT '{}'::jsonb,
    update_method text NOT NULL,
    review_due    date NULL,
    expires_at    date NULL,
    contact       text NULL,
    fallback_source_id text NULL REFERENCES app.fact_sources(source_id),
    synthetic     boolean NOT NULL DEFAULT false,
    state         text NOT NULL CHECK (state IN ('active', 'review', 'stopped')),
    created_at    timestamptz NOT NULL DEFAULT now(),
    updated_at    timestamptz NOT NULL DEFAULT now()
);

COMMENT ON TABLE app.fact_sources IS
    '来源登记卡；S 等级按来源×资料类型生效，不是对供应商的永久评价';

CREATE TABLE IF NOT EXISTS app.fact_source_refs (
    source_id     text NOT NULL REFERENCES app.fact_sources(source_id) ON DELETE CASCADE,
    entity_type   text NOT NULL CHECK (entity_type IN ('competition', 'team', 'match')),
    external_id   text NOT NULL,
    internal_id   text NOT NULL,
    mapping_version integer NOT NULL DEFAULT 1,
    valid_from    timestamptz NOT NULL DEFAULT now(),
    valid_to      timestamptz NULL,
    PRIMARY KEY (source_id, entity_type, external_id, valid_from)
);

CREATE INDEX IF NOT EXISTS fact_source_refs_internal_idx
    ON app.fact_source_refs (entity_type, internal_id) WHERE valid_to IS NULL;

-- 同一来源的同一外部对象只允许一条有效映射；先清理历史重复再建唯一索引
DELETE FROM app.fact_source_refs a
USING app.fact_source_refs b
WHERE a.valid_to IS NULL AND b.valid_to IS NULL
  AND a.source_id = b.source_id
  AND a.entity_type = b.entity_type
  AND a.external_id = b.external_id
  AND a.valid_from > b.valid_from;

CREATE UNIQUE INDEX IF NOT EXISTS fact_source_refs_active_uk
    ON app.fact_source_refs (source_id, entity_type, external_id)
    WHERE valid_to IS NULL;

COMMENT ON TABLE app.fact_source_refs IS
    '来源外部 ID 与内部 ID 的映射；外部 ID 永不作主键；同一来源同一对象只有一条有效映射';

CREATE TABLE IF NOT EXISTS app.schedule_changes (
    change_id     text PRIMARY KEY,
    match_id      text NOT NULL REFERENCES app.matches(match_id) ON DELETE CASCADE,
    source_id     text NOT NULL REFERENCES app.fact_sources(source_id),
    change_type   text NOT NULL CHECK (change_type IN ('created', 'time_updated', 'postponed', 'cancelled', 'status_updated')),
    old_kickoff   timestamptz NULL,
    new_kickoff   timestamptz NULL,
    old_status    text NULL,
    new_status    text NULL,
    detected_at   timestamptz NOT NULL DEFAULT now(),
    source_version text NOT NULL
);

CREATE INDEX IF NOT EXISTS schedule_changes_match_idx
    ON app.schedule_changes (match_id, detected_at DESC);

COMMENT ON TABLE app.schedule_changes IS
    '赛程创建/改期/取消审计；旧时间只作历史，不回到当前计划';

CREATE TABLE IF NOT EXISTS app.source_health (
    source_id      text PRIMARY KEY REFERENCES app.fact_sources(source_id) ON DELETE CASCADE,
    reachability   text NOT NULL DEFAULT 'unknown',
    timeliness     text NOT NULL DEFAULT 'unknown',
    completeness   text NOT NULL DEFAULT 'unknown',
    consistency    text NOT NULL DEFAULT 'unknown',
    license_state  text NOT NULL DEFAULT 'unknown',
    quota_state    text NOT NULL DEFAULT 'unknown',
    state          text NOT NULL CHECK (state IN ('unknown', 'healthy', 'observing', 'restricted', 'stopped')),
    last_success_at timestamptz NULL,
    consecutive_failures integer NOT NULL DEFAULT 0,
    updated_at     timestamptz NOT NULL DEFAULT now()
);

COMMENT ON TABLE app.source_health IS
    '来源健康；阈值可配置，首轮为假设值';

ALTER TABLE app.matches
    ADD COLUMN IF NOT EXISTS kickoff_original timestamptz NULL,
    ADD COLUMN IF NOT EXISTS kickoff_original_tz text NULL,
    ADD COLUMN IF NOT EXISTS kickoff_original_raw text NULL,
    ADD COLUMN IF NOT EXISTS kickoff_current timestamptz NULL,
    ADD COLUMN IF NOT EXISTS time_status text NOT NULL DEFAULT 'unknown'
        CHECK (time_status IN ('confirmed', 'tentative', 'unknown')),
    ADD COLUMN IF NOT EXISTS source_id text NULL REFERENCES app.fact_sources(source_id),
    ADD COLUMN IF NOT EXISTS fetched_at timestamptz NULL,
    ADD COLUMN IF NOT EXISTS source_version text NULL,
    ADD COLUMN IF NOT EXISTS quality_flags jsonb NOT NULL DEFAULT '{}'::jsonb;

-- 时间未知是有效状态：允许 kickoff_at 为空，由 time_status 表达
ALTER TABLE app.matches ALTER COLUMN kickoff_at DROP NOT NULL;

-- 回填既有演示场次：原定=当前=kickoff_at，可靠性按已确认处理
UPDATE app.matches
SET kickoff_original = coalesce(kickoff_original, kickoff_at),
    kickoff_current  = coalesce(kickoff_current, kickoff_at),
    kickoff_original_raw = coalesce(kickoff_original_raw, kickoff_at::text),
    time_status = CASE WHEN time_status = 'unknown' THEN 'confirmed' ELSE time_status END
WHERE kickoff_original IS NULL OR kickoff_current IS NULL;

ALTER TABLE app.matches DROP CONSTRAINT IF EXISTS matches_status_check;
ALTER TABLE app.matches ADD CONSTRAINT matches_status_check
    CHECK (status IN ('scheduled', 'live', 'finished', 'postponed', 'cancelled', 'interrupted'));

-- 合成来源：唯一允许的 S1 来源，仅内部演练
INSERT INTO app.fact_sources
    (source_id, name, legal_entity, tier, license_scope, allowed_data, coverage,
     update_method, review_due, expires_at, contact, synthetic, state)
VALUES
    ('demo-fixture', '测试赛程 Fixture', '内部演练', 'S1',
     'internal-drill-only',
     '{"schedule": true, "events": false, "media": false}'::jsonb,
     '{"competitions": ["comp-demo-league"]}'::jsonb,
     'manual-refresh', NULL, NULL, NULL, true, 'active')
ON CONFLICT (source_id) DO NOTHING;

INSERT INTO app.source_health (source_id, state)
VALUES ('demo-fixture', 'unknown')
ON CONFLICT (source_id) DO NOTHING;

INSERT INTO app.schema_migrations (version, description)
VALUES ('0010', 'i1: sources, source refs, schedule changes, source health')
ON CONFLICT (version) DO NOTHING;

COMMIT;

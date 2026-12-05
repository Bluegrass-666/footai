-- wc2026-final: 2026 世界杯决赛（阿根廷 0–1 西班牙）演示数据
-- 只插入场次、来源与映射；不写事实账本。事件由 replay-stream 导入。
-- 可重复执行。
--
-- 说明：事件按 2026-07-19 MetLife Stadium 的公开赛报整理（0:0 后加时 106'
-- 费兰·托雷斯绝杀、恩佐两黄下场），只用于内部演示。
-- 加时的两个半节没有对应的阶段事件取值，所以 91' 之后只记录事件本身。

INSERT INTO app.matches (match_id, home_team, away_team, kickoff_at, status)
VALUES ('wc2026-final-arg-esp', '阿根廷', '西班牙', '2026-07-19 19:00:00+00', 'finished')
ON CONFLICT (match_id) DO UPDATE
SET home_team = EXCLUDED.home_team,
    away_team = EXCLUDED.away_team,
    status    = EXCLUDED.status;

INSERT INTO app.match_snapshots (match_id, version, state, score_home, score_away)
VALUES ('wc2026-final-arg-esp', 1, 'waiting', NULL, NULL)
ON CONFLICT (match_id, version) DO NOTHING;

INSERT INTO app.fact_sources (
    source_id, name, legal_entity, tier, license_scope,
    allowed_data, coverage, update_method,
    review_due, expires_at, contact, fallback_source_id, synthetic, state
)
VALUES (
    'wc2026-final-report',
    'WC2026 Final Match Report',
    'public match reports (various)',
    'S3',
    'public-match-report; internal-demo-only',
    '{"slots":["goal_event","card_event","substitution","referee_decision","period_event","match_end"]}'::jsonb,
    '{"matches":["wc2026-final-arg-esp"]}'::jsonb,
    'manual-import',
    DATE '2027-03-01',
    NULL,
    NULL,
    NULL,
    false,
    'active'
)
ON CONFLICT (source_id) DO UPDATE
SET name          = EXCLUDED.name,
    legal_entity  = EXCLUDED.legal_entity,
    license_scope = EXCLUDED.license_scope,
    allowed_data  = EXCLUDED.allowed_data,
    synthetic     = EXCLUDED.synthetic,
    coverage      = EXCLUDED.coverage,
    updated_at    = now();

INSERT INTO app.fact_source_refs (source_id, entity_type, external_id, internal_id)
SELECT 'wc2026-final-report', 'match', 'wc2026-final-arg-esp', 'wc2026-final-arg-esp'
WHERE NOT EXISTS (
    SELECT 1 FROM app.fact_source_refs
    WHERE source_id = 'wc2026-final-report' AND entity_type = 'match'
      AND external_id = 'wc2026-final-arg-esp' AND valid_to IS NULL
);

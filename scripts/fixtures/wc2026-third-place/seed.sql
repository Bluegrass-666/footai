-- wc2026-third-place: 2026 世界杯季军赛（法国 4–6 英格兰）演示数据
-- 只插入场次、来源与映射；不写事实账本。事件由 replay-stream 导入。
-- 可重复执行。

INSERT INTO app.matches (match_id, home_team, away_team, kickoff_at, status)
VALUES ('wc2026-fra-eng', '法国', '英格兰', '2026-07-18 19:00:00+00', 'finished')
ON CONFLICT (match_id) DO NOTHING;

INSERT INTO app.match_snapshots (match_id, version, state, score_home, score_away)
VALUES ('wc2026-fra-eng', 1, 'waiting', NULL, NULL)
ON CONFLICT (match_id, version) DO NOTHING;

INSERT INTO app.fact_sources (
    source_id, name, legal_entity, tier, license_scope,
    allowed_data, coverage, update_method,
    review_due, expires_at, contact, fallback_source_id, synthetic, state
)
VALUES (
    'wc2026-report',
    'WC2026 Third-place Match Report',
    'public match reports (various)',
    'S3',
    'public-match-report; internal-demo-only',
    '{"slots":["goal_event","card_event","substitution","referee_decision"]}'::jsonb,
    '{"matches":["wc2026-fra-eng"]}'::jsonb,
    'manual-import',
    DATE '2027-03-01',
    NULL,
    NULL,
    NULL,
    false,
    'active'
)
ON CONFLICT (source_id) DO UPDATE
SET coverage = EXCLUDED.coverage,
    updated_at = now();

INSERT INTO app.fact_source_refs (source_id, entity_type, external_id, internal_id)
SELECT 'wc2026-report', 'match', 'wc2026-fra-eng', 'wc2026-fra-eng'
WHERE NOT EXISTS (
    SELECT 1 FROM app.fact_source_refs
    WHERE source_id = 'wc2026-report' AND entity_type = 'match'
      AND external_id = 'wc2026-fra-eng' AND valid_to IS NULL
);

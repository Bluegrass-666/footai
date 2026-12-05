-- epl2026-liv-mun: 英超第 11 轮（利物浦 4–0 曼联）演示数据
-- 只插入场次、来源与映射；不写事实账本。事件由 replay-stream 导入。
-- 可重复执行。
--
-- 说明：事件按 2026-11-22 安菲尔德的公开赛报整理（北京时间 11-23 00:30 开球）。
-- 第 8 分钟约罗直红；索博斯洛伊任意球、维尔茨、恩古莫哈、穆尼奥斯各入一球。

INSERT INTO app.matches (match_id, home_team, away_team, kickoff_at, status)
VALUES ('epl2026-liv-mun', '利物浦', '曼联', '2026-11-22 16:30:00+00', 'finished')
ON CONFLICT (match_id) DO UPDATE
SET home_team       = EXCLUDED.home_team,
    away_team       = EXCLUDED.away_team,
    kickoff_at      = EXCLUDED.kickoff_at,
    kickoff_current = EXCLUDED.kickoff_at,
    time_status     = 'confirmed',
    status          = EXCLUDED.status;

INSERT INTO app.match_snapshots (match_id, version, state, score_home, score_away)
VALUES ('epl2026-liv-mun', 1, 'waiting', NULL, NULL)
ON CONFLICT (match_id, version) DO NOTHING;

INSERT INTO app.fact_sources (
    source_id, name, legal_entity, tier, license_scope,
    allowed_data, coverage, update_method,
    review_due, expires_at, contact, fallback_source_id, synthetic, state
)
VALUES (
    'epl2026-liv-mun-report',
    'EPL 2026 Liverpool v Man Utd Match Report',
    'public match reports (various)',
    'S3',
    'public-match-report; internal-demo-only',
    '{"slots":["goal_event","card_event","substitution","referee_decision","period_event","match_end"]}'::jsonb,
    '{"matches":["epl2026-liv-mun"]}'::jsonb,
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
SELECT 'epl2026-liv-mun-report', 'match', 'epl2026-liv-mun', 'epl2026-liv-mun'
WHERE NOT EXISTS (
    SELECT 1 FROM app.fact_source_refs
    WHERE source_id = 'epl2026-liv-mun-report' AND entity_type = 'match'
      AND external_id = 'epl2026-liv-mun' AND valid_to IS NULL
);

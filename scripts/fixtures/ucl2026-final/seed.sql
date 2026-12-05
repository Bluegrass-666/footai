-- ucl2026-final: 2025-26 欧冠决赛（巴黎圣日耳曼 1–1 阿森纳，加时后点球 4:3）演示数据
-- 只插入场次、来源与映射；不写事实账本。事件由 replay-stream 导入。
-- 可重复执行。
--
-- 说明：事件按 2026-05-30 布达佩斯普斯卡什竞技场的公开赛报整理。
-- 点球大战不在事实槽位里，所以账本只到 120 分钟的 1:1；晋级/夺冠判定不写入事实域。

INSERT INTO app.matches (match_id, home_team, away_team, kickoff_at, status)
VALUES ('ucl2026-final-psg-ars', '巴黎圣日耳曼', '阿森纳', '2026-05-30 19:00:00+00', 'finished')
ON CONFLICT (match_id) DO UPDATE
SET home_team      = EXCLUDED.home_team,
    away_team      = EXCLUDED.away_team,
    kickoff_at     = EXCLUDED.kickoff_at,
    kickoff_current = EXCLUDED.kickoff_at,
    time_status    = 'confirmed',
    status         = EXCLUDED.status;

INSERT INTO app.match_snapshots (match_id, version, state, score_home, score_away)
VALUES ('ucl2026-final-psg-ars', 1, 'waiting', NULL, NULL)
ON CONFLICT (match_id, version) DO NOTHING;

INSERT INTO app.fact_sources (
    source_id, name, legal_entity, tier, license_scope,
    allowed_data, coverage, update_method,
    review_due, expires_at, contact, fallback_source_id, synthetic, state
)
VALUES (
    'ucl2026-final-report',
    'UCL 2026 Final Match Report',
    'public match reports (various)',
    'S3',
    'public-match-report; internal-demo-only',
    '{"slots":["goal_event","card_event","substitution","referee_decision","period_event","match_end"]}'::jsonb,
    '{"matches":["ucl2026-final-psg-ars"]}'::jsonb,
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
SELECT 'ucl2026-final-report', 'match', 'ucl2026-final-psg-ars', 'ucl2026-final-psg-ars'
WHERE NOT EXISTS (
    SELECT 1 FROM app.fact_source_refs
    WHERE source_id = 'ucl2026-final-report' AND entity_type = 'match'
      AND external_id = 'ucl2026-final-psg-ars' AND valid_to IS NULL
);

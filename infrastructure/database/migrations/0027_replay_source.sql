-- 0027_replay_source.sql —— 合成回放来源登记
-- @domain:        比赛事实域
-- @retention:     R3（事实治理：来源登记与账本同域，不含用户资料）
-- @purpose:       让合成回放事实流有唯一来源身份，可被账本引用、投影与审计
-- @data-impact:   app.fact_sources 新增一行 demo-replay；app.fact_source_refs 新增一条 match 映射；
--                 不改表结构、不改既有行
-- @compat:        只插入：ON CONFLICT DO NOTHING；旧代码与旧读路径不读取该行
-- @rollback:      把 demo-replay 置 stopped（不删行）；代码回退后该行保留但无人使用
-- @deletion:      合成数据，不含任何用户资料；演示环境销毁时随库删除，无保留期义务
-- @verify:        check-migrations.ps1；连续执行两遍第二遍无新增；facts 测试读取该行

BEGIN;

INSERT INTO app.fact_sources (
    source_id, name, legal_entity, tier, license_scope,
    allowed_data, coverage, update_method,
    review_due, expires_at, contact, fallback_source_id, synthetic, state
)
VALUES (
    'demo-replay',
    'Demo Replay',
    'synthetic (demo only)',
    'S3',
    'synthetic-demo-only',
    '{"slots":["match_stage","goal_event","match_end"]}'::jsonb,
    '{"matches":["demo-001"]}'::jsonb,
    'replay-driver',
    DATE '2027-03-01',
    NULL,
    NULL,
    NULL,
    true,
    'active'
)
ON CONFLICT (source_id) DO NOTHING;

-- 回放脚本用 external_id = demo-001 指向既有演示场次；账本按 fact_source_refs
-- 解析外部场次，缺这条映射会让回放在写入前失败。
INSERT INTO app.fact_source_refs (source_id, entity_type, external_id, internal_id)
SELECT 'demo-replay', 'match', 'demo-001', 'demo-001'
WHERE NOT EXISTS (
    SELECT 1 FROM app.fact_source_refs
    WHERE source_id = 'demo-replay' AND entity_type = 'match'
      AND external_id = 'demo-001' AND valid_to IS NULL
);

INSERT INTO app.schema_migrations (version, description)
VALUES ('0027', 'f-replay: synthetic replay fact stream source')
ON CONFLICT (version) DO NOTHING;

COMMIT;

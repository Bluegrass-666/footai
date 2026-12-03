-- 0029_user_feedback.sql —— 处置记录新增「用户反馈」类别
-- @domain:        运营责任域
-- @retention:     R4（受限责任：处置记录保留 180 天，不含用户内容）
-- @purpose:       让通用反馈/举报能写入既有隔离处置表，而不复用「越界反馈」类别
-- @data-impact:   app.risk_events 的 kind CHECK 增加 user_feedback；不改列、不写行
-- @compat:        只放宽枚举：既有四类与历史行仍合法；旧代码写入不受影响
-- @rollback:      回退代码后新类别行保留但无人读取；收窄 CHECK 需另立迁移并确认无新类别数据
-- @deletion:      按既有 180 天到期清理；不新增用户资料类别
-- @verify:        check-migrations.ps1；连续执行两遍；旧类别仍可写、未登记类别仍被拒绝

BEGIN;

ALTER TABLE app.risk_events
    DROP CONSTRAINT IF EXISTS risk_events_kind_check;

ALTER TABLE app.risk_events
    ADD CONSTRAINT risk_events_kind_check CHECK (kind IN (
        'guardrail', 'boundary_feedback', 'human_escalation', 'deletion_anomaly',
        'user_feedback'
    ));

INSERT INTO app.schema_migrations (version, description)
VALUES ('0029', 'fb: user feedback and report risk event kind')
ON CONFLICT (version) DO NOTHING;

COMMIT;

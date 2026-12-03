-- 0031_proactive_kinds.sql —— 主动提醒分类与事件关联
-- @domain:        本场陪看运行域
-- @retention:     R1（随会话生命周期；会话删除即级联清理）
-- @purpose:       让用户按类别授权主动提醒，并让投递能关联事件身份以支持更正提醒
-- @data-impact:   app.watch_sessions 增 proactive_kinds jsonb（默认 ["goal"]）；app.delivery_actions 增 event_key 可空文本列
-- @compat:        只扩展：新列有默认值或可空，旧代码不受影响；无回填
-- @rollback:      回退代码后两列保留但无人读取；不删除列
-- @deletion:      proactive_kinds 随会话删除；event_key 随投递动作与会话级联删除；不含用户内容
-- @verify:        check-migrations.ps1；连续执行两遍；默认值与分类校验

BEGIN;

ALTER TABLE app.watch_sessions
    ADD COLUMN IF NOT EXISTS proactive_kinds jsonb NOT NULL DEFAULT '["goal"]'::jsonb;

ALTER TABLE app.delivery_actions
    ADD COLUMN IF NOT EXISTS event_key text NULL;

COMMENT ON COLUMN app.watch_sessions.proactive_kinds IS
    '允许的主动提醒类别子集：goal / key_decision / correction；默认只含 goal';

COMMENT ON COLUMN app.delivery_actions.event_key IS
    '关联事件身份；用于更正提醒去重与"是否推送过原事件"判断';

INSERT INTO app.schema_migrations (version, description)
VALUES ('0031', 'pr2: proactive kinds and delivery event key')
ON CONFLICT (version) DO NOTHING;

COMMIT;

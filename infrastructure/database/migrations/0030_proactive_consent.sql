-- 0030_proactive_consent.sql —— 主动提醒授权与投递文案
-- @domain:        本场陪看运行域
-- @retention:     R1（随会话生命周期；会话删除即级联清理）
-- @purpose:       记录用户是否允许关键节点主动提醒，并让投递动作携带系统模板文案
-- @data-impact:   app.watch_sessions 增 allow_proactive 布尔列（默认 false）；app.delivery_actions 增 copy 可空文本列
-- @compat:        只扩展：新列有默认值或可空，旧代码不受影响；无回填
-- @rollback:      回退代码后两列保留但无人读取；不删除列，避免不可逆
-- @deletion:      allow_proactive 随会话删除；copy 随投递动作与会话级联删除；不含用户内容
-- @verify:        check-migrations.ps1；连续执行两遍；默认值与级联删除检查

BEGIN;

ALTER TABLE app.watch_sessions
    ADD COLUMN IF NOT EXISTS allow_proactive boolean NOT NULL DEFAULT false;

ALTER TABLE app.delivery_actions
    ADD COLUMN IF NOT EXISTS copy text NULL;

COMMENT ON COLUMN app.watch_sessions.allow_proactive IS
    '用户是否允许关键节点主动提醒；默认 false，随会话删除，不是部署开关';

COMMENT ON COLUMN app.delivery_actions.copy IS
    '系统模板文案；只含比赛事实与中性收尾，不含用户内容，随会话删除';

INSERT INTO app.schema_migrations (version, description)
VALUES ('0030', 'pr: proactive consent and delivery copy')
ON CONFLICT (version) DO NOTHING;

COMMIT;

-- 0026_auth_attempts.sql —— 身份确认与恢复的失败尝试计数
-- @domain:        身份与会话域
-- @retention:     R1（随会话生命周期，会话删除即清理）
-- @purpose:       让一次性确认码与恢复码在单会话内不可穷举：挑战级次数 + 会话级冷却
-- @data-impact:   app.identity_challenges 增 attempts 列（默认 0）；新增 app.auth_attempts 表
-- @compat:        只扩展：新列有默认值，旧代码不受影响；新表无旧读路径，无回填
-- @rollback:      回滚代码后表与列保留但无人读取，锁定记录暂时失效；不删除表，避免不可逆
-- @deletion:      随 watch_sessions 外键 ON DELETE CASCADE 清理；只存次数与时间，不存任何码值
-- @verify:        check-migrations.ps1；store 测试；scenario-identity-attempts.ps1

BEGIN;

ALTER TABLE app.identity_challenges
    ADD COLUMN IF NOT EXISTS attempts integer NOT NULL DEFAULT 0
    CHECK (attempts >= 0);

CREATE TABLE IF NOT EXISTS app.auth_attempts (
    session_id   text NOT NULL REFERENCES app.watch_sessions(session_id) ON DELETE CASCADE,
    kind         text NOT NULL CHECK (kind IN ('identity', 'recovery')),
    failures     integer NOT NULL DEFAULT 0 CHECK (failures >= 0),
    locked_until timestamptz NULL,
    updated_at   timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (session_id, kind)
);

CREATE INDEX IF NOT EXISTS auth_attempts_updated_idx
    ON app.auth_attempts (updated_at);

COMMENT ON TABLE app.auth_attempts IS
    '身份确认与恢复的失败尝试计数；只存次数与锁定截止时间，不存提交的码值；随会话删除级联清理';

INSERT INTO app.schema_migrations (version, description)
VALUES ('0026', 'w2a: identity and recovery attempt limits')
ON CONFLICT (version) DO NOTHING;

COMMIT;

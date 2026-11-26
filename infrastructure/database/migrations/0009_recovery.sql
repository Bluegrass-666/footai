-- 0009_recovery.sql —— D6：stub 新设备恢复
--
-- 对应 45 号 §3.1「恢复保护」与施工设计 §4.4：
--   · 已在个人设备建立身份的用户，可生成一次性恢复码
--   · 新设备先作为访客进入，再凭恢复码确认；确认前不显示任何私人资料
--   · 恢复成功后，会话挂到已验证主体，原设备仍可继续
--
-- 只存恢复码哈希，不存真实凭据；10 分钟有效，一次性使用。

BEGIN;

CREATE TABLE IF NOT EXISTS app.recovery_codes (
    code_id    text PRIMARY KEY,
    subject_id text NOT NULL REFERENCES app.subjects(subject_id) ON DELETE CASCADE,
    code_hash  text NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    expires_at timestamptz NOT NULL,
    used_at    timestamptz NULL
);

CREATE INDEX IF NOT EXISTS recovery_codes_subject_idx
    ON app.recovery_codes (subject_id) WHERE used_at IS NULL;

COMMENT ON TABLE app.recovery_codes IS
    '一次性恢复码；只存哈希；确认前不返回任何主体信息';

CREATE TABLE IF NOT EXISTS app.recovery_challenges (
    challenge_id text PRIMARY KEY,
    session_id   text NOT NULL REFERENCES app.watch_sessions(session_id) ON DELETE CASCADE,
    subject_id   text NOT NULL REFERENCES app.subjects(subject_id) ON DELETE CASCADE,
    created_at   timestamptz NOT NULL DEFAULT now(),
    expires_at   timestamptz NOT NULL,
    used_at      timestamptz NULL
);

CREATE INDEX IF NOT EXISTS recovery_challenges_session_idx
    ON app.recovery_challenges (session_id) WHERE used_at IS NULL;

COMMENT ON TABLE app.recovery_challenges IS
    '新设备恢复挑战；绑定待恢复会话与主体；确认后才挂接';

INSERT INTO app.schema_migrations (version, description)
VALUES ('0009', 'd6: recovery codes and challenges')
ON CONFLICT (version) DO NOTHING;

COMMIT;

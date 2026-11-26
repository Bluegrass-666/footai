-- 0008_user_observations.sql —— D4：用户观察只服务本场
--
-- 对应 45 号 §6.2 与 §1.1 第一条红线：
--   · 观察只关联会话与场次，不关联主体、不跨场保存
--   · 观察不进入公共快照、不进入任何公开接口
--   · 会话结束或到期后按保留期清理（当前随会话期限）
--
-- 本迁移只建结构，不写入任何真实用户内容。

BEGIN;

CREATE TABLE IF NOT EXISTS app.user_observations (
    observation_id text PRIMARY KEY,
    session_id     text NOT NULL REFERENCES app.watch_sessions(session_id) ON DELETE CASCADE,
    match_id       text NOT NULL REFERENCES app.matches(match_id),
    content        text NOT NULL CHECK (char_length(content) BETWEEN 1 AND 500),
    handling_state text NOT NULL DEFAULT 'received'
        CHECK (handling_state IN ('received', 'waiting_confirmation', 'resolved')),
    created_at     timestamptz NOT NULL DEFAULT now(),
    expires_at     timestamptz NOT NULL
);

CREATE INDEX IF NOT EXISTS user_observations_session_idx
    ON app.user_observations (session_id, created_at DESC);

COMMENT ON TABLE app.user_observations IS
    '用户在本场说出的内容；只服务本场，不出站、不写快照、不升级为资料';

INSERT INTO app.schema_migrations (version, description)
VALUES ('0008', 'd4: user observations isolated to session')
ON CONFLICT (version) DO NOTHING;

COMMIT;

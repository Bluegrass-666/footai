-- 0007_subjects_and_profile.sql —— D3：身份主体、资料对象、授权与删除扩展
--
-- 对应 45 号 §3.4（身份转换）、§6.3（资料对象）、§7.1（逻辑集合）与 DEC-0003：
--   · 单一 subjects 表，kind = guest / verified；访客无持久资料权（服务层强制）
--   · 身份确认走 stub：一次性挑战，10 分钟有效；不存真实凭据
--   · 偏好/提醒/共同记录只能挂在 verified 主体上
--   · 删除先写墓碑（撤回屏障），再改状态；墓碑类型扩展到资料对象
--
-- 本迁移只建结构，不写入任何真实用户内容。

BEGIN;

-- ---------------------------------------------------------------------------
-- 1. 身份主体
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS app.subjects (
    subject_id   text PRIMARY KEY,
    kind         text NOT NULL CHECK (kind IN ('guest', 'verified')),
    state        text NOT NULL CHECK (state IN ('active', 'restricted', 'recovery_pending', 'closing', 'closed')),
    display_name text NULL CHECK (display_name IS NULL OR char_length(display_name) <= 40),
    created_at   timestamptz NOT NULL DEFAULT now(),
    upgraded_at  timestamptz NULL,
    expires_at   timestamptz NULL,
    closed_at    timestamptz NULL,
    CONSTRAINT subjects_guest_expiry CHECK (kind <> 'guest' OR expires_at IS NOT NULL),
    CONSTRAINT subjects_verified_no_expiry CHECK (kind <> 'verified' OR expires_at IS NULL),
    CONSTRAINT subjects_closed_time CHECK (state <> 'closed' OR closed_at IS NOT NULL)
);

COMMENT ON TABLE app.subjects IS
    '身份主体；访客行随会话清理，verified 行不自动过期；不保存情绪、偏好内容或关系评分';

ALTER TABLE app.watch_sessions
    ADD COLUMN IF NOT EXISTS subject_id text NULL;

ALTER TABLE app.watch_sessions
    DROP CONSTRAINT IF EXISTS watch_sessions_subject_id_fkey;
ALTER TABLE app.watch_sessions
    ADD CONSTRAINT watch_sessions_subject_id_fkey
    FOREIGN KEY (subject_id) REFERENCES app.subjects(subject_id) ON DELETE SET NULL;

-- 回填：已有会话各配一个访客主体（随机 id），期限与会话一致
CREATE TEMP TABLE _subject_backfill ON COMMIT DROP AS
SELECT session_id, gen_random_uuid()::text AS subject_id
FROM app.watch_sessions
WHERE subject_id IS NULL;

INSERT INTO app.subjects (subject_id, kind, state, expires_at)
SELECT b.subject_id, 'guest', 'active', s.expires_at
FROM _subject_backfill b
JOIN app.watch_sessions s USING (session_id);

UPDATE app.watch_sessions s
SET subject_id = b.subject_id
FROM _subject_backfill b
WHERE s.session_id = b.session_id;

-- ---------------------------------------------------------------------------
-- 2. 身份确认挑战（stub）
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS app.identity_challenges (
    challenge_id text PRIMARY KEY,
    session_id   text NOT NULL REFERENCES app.watch_sessions(session_id) ON DELETE CASCADE,
    display_name text NULL CHECK (display_name IS NULL OR char_length(display_name) <= 40),
    code_hash    text NOT NULL,
    created_at   timestamptz NOT NULL DEFAULT now(),
    expires_at   timestamptz NOT NULL,
    used_at      timestamptz NULL
);

COMMENT ON TABLE app.identity_challenges IS
    '一次性身份确认挑战；只存验证码哈希，不存真实凭据；stub 仅用于本地验证流程';

CREATE INDEX IF NOT EXISTS identity_challenges_session_idx
    ON app.identity_challenges (session_id) WHERE used_at IS NULL;

-- ---------------------------------------------------------------------------
-- 3. 资料对象（只挂 verified 主体，服务层强制）
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS app.preferences (
    preference_id text PRIMARY KEY,
    subject_id    text NOT NULL REFERENCES app.subjects(subject_id) ON DELETE CASCADE,
    kind          text NOT NULL CHECK (kind IN ('info_density', 'sound_mode', 'low_motion_default', 'quiet_default')),
    value         jsonb NOT NULL,
    purpose       text NOT NULL CHECK (char_length(purpose) BETWEEN 1 AND 200),
    scope         text NOT NULL DEFAULT 'cross_match',
    state         text NOT NULL CHECK (state IN ('active', 'paused', 'deleted')),
    version       integer NOT NULL DEFAULT 1 CHECK (version > 0),
    created_at    timestamptz NOT NULL DEFAULT now(),
    updated_at    timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS preferences_subject_idx
    ON app.preferences (subject_id, state);

ALTER TABLE app.preferences ALTER COLUMN state SET DEFAULT 'active';

COMMENT ON TABLE app.preferences IS
    '用户明确选择；只描述选择，不描述人格；访客不可写入（服务层拒绝）';

CREATE TABLE IF NOT EXISTS app.reminders (
    reminder_id  text PRIMARY KEY,
    subject_id   text NOT NULL REFERENCES app.subjects(subject_id) ON DELETE CASCADE,
    match_id     text NOT NULL REFERENCES app.matches(match_id),
    channel      text NOT NULL CHECK (channel IN ('in_app')),
    permitted    boolean NOT NULL DEFAULT true,
    state        text NOT NULL CHECK (state IN ('scheduled', 'cancelled', 'expired', 'fired')),
    fires_at     timestamptz NOT NULL,
    created_at   timestamptz NOT NULL DEFAULT now(),
    cancelled_at timestamptz NULL
);

CREATE UNIQUE INDEX IF NOT EXISTS reminders_subject_match_channel_uk
    ON app.reminders (subject_id, match_id, channel);

ALTER TABLE app.reminders ALTER COLUMN state SET DEFAULT 'scheduled';

CREATE TABLE IF NOT EXISTS app.shared_records (
    record_id  text PRIMARY KEY,
    subject_id text NOT NULL REFERENCES app.subjects(subject_id) ON DELETE CASCADE,
    match_id   text NOT NULL REFERENCES app.matches(match_id),
    summary    text NOT NULL CHECK (char_length(summary) BETWEEN 1 AND 280),
    purpose    text NOT NULL DEFAULT 'user_saved_moment',
    visibility text NOT NULL DEFAULT 'private' CHECK (visibility IN ('private')),
    state      text NOT NULL CHECK (state IN ('active', 'deleted')),
    created_at timestamptz NOT NULL DEFAULT now(),
    deleted_at timestamptz NULL
);

COMMENT ON TABLE app.shared_records IS
    '用户主动保存的简短摘要；不含角色感受或脆弱内容';

ALTER TABLE app.shared_records ALTER COLUMN state SET DEFAULT 'active';

-- ---------------------------------------------------------------------------
-- 4. 授权
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS app.authorization_grants (
    grant_id    text PRIMARY KEY,
    subject_id  text NOT NULL REFERENCES app.subjects(subject_id) ON DELETE CASCADE,
    action      text NOT NULL,
    object_type text NOT NULL,
    object_id   text NOT NULL,
    scope       text NOT NULL,
    granted_at  timestamptz NOT NULL DEFAULT now(),
    expires_at  timestamptz NULL,
    revoked_at  timestamptz NULL,
    source      text NOT NULL DEFAULT 'user'
);

CREATE INDEX IF NOT EXISTS authorization_grants_subject_idx
    ON app.authorization_grants (subject_id);

-- ---------------------------------------------------------------------------
-- 5. 幂等键
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS app.idempotency_keys (
    scope           text NOT NULL,
    idem_key        text NOT NULL,
    request_hash    text NOT NULL,
    response_status integer NULL,
    response_body   jsonb NULL,
    created_at      timestamptz NOT NULL DEFAULT now(),
    expires_at      timestamptz NOT NULL,
    PRIMARY KEY (scope, idem_key)
);

-- ---------------------------------------------------------------------------
-- 6. 墓碑类型扩展：资料对象与身份主体
-- ---------------------------------------------------------------------------
ALTER TABLE app.privacy_tombstones
    DROP CONSTRAINT IF EXISTS privacy_tombstones_object_type_check;
ALTER TABLE app.privacy_tombstones
    ADD CONSTRAINT privacy_tombstones_object_type_check
    CHECK (object_type IN ('watch_session', 'preference', 'reminder', 'shared_record', 'identity_subject'));

INSERT INTO app.schema_migrations (version, description)
VALUES ('0007', 'd3: subjects, preferences, reminders, shared records, grants, idempotency')
ON CONFLICT (version) DO NOTHING;

COMMIT;

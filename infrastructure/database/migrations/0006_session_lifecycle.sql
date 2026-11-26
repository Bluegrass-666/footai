-- 0006_session_lifecycle.sql —— D2：会话到期、暂停与设备环境
--
-- 对应 45 号 §5.1（活动边界/设备环境）、§5.2（暂停中）、37 号 §2.3（期限可见）：
--   · 访客会话有绝对上限与空闲超时；到期即结束，不可复活
--   · paused 不是"后台继续累积"：结束、到期的判定对 paused 同样生效
--   · 设备环境（个人/共享显示、可见性档位）是会话属性，不是身份切换
--
-- 首轮参数（施工设计 §10.1，可配置但需新决策）：
--   空闲超时 30 分钟；绝对上限 6 小时。写入时由服务端计算 expires_at。
--   本迁移只回填已有行，不改变既有语义。

BEGIN;

ALTER TABLE app.watch_sessions
    DROP CONSTRAINT IF EXISTS watch_sessions_state_check;
ALTER TABLE app.watch_sessions
    ADD CONSTRAINT watch_sessions_state_check
    CHECK (state IN ('active', 'paused', 'ended', 'deleted'));

ALTER TABLE app.watch_sessions
    ADD COLUMN IF NOT EXISTS expires_at timestamptz NULL,
    ADD COLUMN IF NOT EXISTS last_seen_at timestamptz NULL,
    ADD COLUMN IF NOT EXISTS display_mode text NOT NULL DEFAULT 'personal',
    ADD COLUMN IF NOT EXISTS visibility_profile text NOT NULL DEFAULT 'private',
    ADD COLUMN IF NOT EXISTS ended_reason text NULL;

-- 回填：已有会话按创建时间补绝对期限；最后活动时间取结束时间或开始时间
UPDATE app.watch_sessions
SET expires_at = coalesce(expires_at, started_at + interval '6 hours'),
    last_seen_at = coalesce(last_seen_at, ended_at, started_at)
WHERE expires_at IS NULL OR last_seen_at IS NULL;

ALTER TABLE app.watch_sessions
    ALTER COLUMN expires_at SET NOT NULL,
    ALTER COLUMN last_seen_at SET NOT NULL;

ALTER TABLE app.watch_sessions
    DROP CONSTRAINT IF EXISTS watch_sessions_ended_consistency;
ALTER TABLE app.watch_sessions
    ADD CONSTRAINT watch_sessions_ended_consistency
    CHECK ((state IN ('ended', 'deleted') AND ended_at IS NOT NULL)
        OR (state IN ('active', 'paused') AND ended_at IS NULL));

ALTER TABLE app.watch_sessions
    DROP CONSTRAINT IF EXISTS watch_sessions_display_mode_check;
ALTER TABLE app.watch_sessions
    ADD CONSTRAINT watch_sessions_display_mode_check
    CHECK (display_mode IN ('personal', 'shared'));

ALTER TABLE app.watch_sessions
    DROP CONSTRAINT IF EXISTS watch_sessions_visibility_check;
ALTER TABLE app.watch_sessions
    ADD CONSTRAINT watch_sessions_visibility_check
    CHECK (visibility_profile IN ('private', 'shared'));

-- 共享可见性只能出现在共享显示下；切回个人必须同时收缩可见性
ALTER TABLE app.watch_sessions
    DROP CONSTRAINT IF EXISTS watch_sessions_visibility_requires_shared;
ALTER TABLE app.watch_sessions
    ADD CONSTRAINT watch_sessions_visibility_requires_shared
    CHECK (display_mode = 'shared' OR visibility_profile = 'private');

ALTER TABLE app.watch_sessions
    DROP CONSTRAINT IF EXISTS watch_sessions_ended_reason_check;
ALTER TABLE app.watch_sessions
    ADD CONSTRAINT watch_sessions_ended_reason_check
    CHECK (ended_reason IS NULL OR ended_reason IN ('user', 'expired'));

COMMENT ON COLUMN app.watch_sessions.expires_at IS '绝对到期时间；到期即结束，不可复活';
COMMENT ON COLUMN app.watch_sessions.last_seen_at IS '最后活动时间；用于空闲超时，界面对用户展示的最早保留时刻由此计算';
COMMENT ON COLUMN app.watch_sessions.ended_reason IS 'user = 用户结束；expired = 到期结束；不用于关系化解释';
COMMENT ON COLUMN app.watch_sessions.display_mode IS '设备环境：personal / shared；不是身份切换';
COMMENT ON COLUMN app.watch_sessions.visibility_profile IS '可见性档位：private / shared；shared 只在 shared 显示下成立';

INSERT INTO app.schema_migrations (version, description)
VALUES ('0006', 'd2: session expiry, pause, device environment')
ON CONFLICT (version) DO NOTHING;

COMMIT;

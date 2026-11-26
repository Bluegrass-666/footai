-- 0002_matches_and_sessions.sql —— S3 垂直切片所需的最小结构
--
-- 只建三张表，对应 45 号 §7.1 的三个核心集合：
--   app.matches          场次元信息（与用户资料分离）
--   app.match_snapshots  当前公开最小状态（版本化、由事实投影）
--   app.watch_sessions   本场会话（结束后拒绝新写入与自动呈现）
--
-- 约束：
--   · 会话只表达"访客本场"，不建立稳定身份（45 号 §3.3）
--   · 会话状态只有 active / ended，结束不可逆（45 号 §5.2）
--   · control_version 单调递增，用于丢弃迟到的旧指令
--   · 演示数据一律使用 demo- 前缀与"测试"字样，不得含真实赛事或用户内容

BEGIN;

CREATE TABLE IF NOT EXISTS app.matches (
    match_id    text        PRIMARY KEY,
    home_team   text        NOT NULL,
    away_team   text        NOT NULL,
    kickoff_at  timestamptz NOT NULL,
    status      text        NOT NULL
        CHECK (status IN ('scheduled', 'live', 'finished', 'postponed')),
    created_at  timestamptz NOT NULL DEFAULT now()
);

COMMENT ON TABLE app.matches IS '场次元信息；不含用户资料与关系标签';

CREATE TABLE IF NOT EXISTS app.match_snapshots (
    match_id    text        NOT NULL REFERENCES app.matches(match_id),
    version     integer     NOT NULL CHECK (version > 0),
    state       text        NOT NULL
        CHECK (state IN ('waiting', 'confirmed', 'conflicted', 'unavailable')),
    score_home  integer     NULL,
    score_away  integer     NULL,
    updated_at  timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (match_id, version)
);

COMMENT ON TABLE app.match_snapshots IS '当前公开最小状态；只能由有效事实投影，用户端不可写入';

CREATE TABLE IF NOT EXISTS app.watch_sessions (
    session_id       text        PRIMARY KEY,
    match_id         text        NOT NULL REFERENCES app.matches(match_id),
    subject_kind     text        NOT NULL CHECK (subject_kind IN ('guest')),
    state            text        NOT NULL CHECK (state IN ('active', 'ended')),
    mode             text        NOT NULL CHECK (mode IN ('quiet')),
    control_version  integer     NOT NULL DEFAULT 1 CHECK (control_version > 0),
    started_at       timestamptz NOT NULL DEFAULT now(),
    ended_at         timestamptz NULL,
    CONSTRAINT watch_sessions_ended_consistency
        CHECK ((state = 'ended' AND ended_at IS NOT NULL)
            OR (state = 'active' AND ended_at IS NULL))
);

COMMENT ON TABLE app.watch_sessions IS '访客本场会话；结束后拒绝自动呈现与新写入';

CREATE INDEX IF NOT EXISTS watch_sessions_match_idx
    ON app.watch_sessions (match_id, state);

-- 演示数据：明显虚构，仅用于本机验证"进入—结束"路径
INSERT INTO app.matches (match_id, home_team, away_team, kickoff_at, status)
VALUES ('demo-001', '测试主队', '测试客队', now() - interval '20 minutes', 'live')
ON CONFLICT (match_id) DO NOTHING;

INSERT INTO app.match_snapshots (match_id, version, state, score_home, score_away)
VALUES ('demo-001', 1, 'waiting', NULL, NULL)
ON CONFLICT (match_id, version) DO NOTHING;

INSERT INTO app.schema_migrations (version, description)
VALUES ('0002', 's3: matches, snapshots, watch_sessions')
ON CONFLICT (version) DO NOTHING;

COMMIT;

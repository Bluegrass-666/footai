-- 0005_privacy_deletion.sql —— S4：删除本场数据与撤回屏障
--
-- 对应 38 号 §6.3 / §6.4 与 56 号 §7：
--   · 撤回屏障（墓碑）先于清理建立，阻止迟到写入把内容带回来
--   · 删除状态：requested → barrier_applied → completed
--   · 删除范围首轮只支持最小的一类：整场会话
--
-- 幂等：同一 (session_id, scope) 只允许存在一条请求记录，重复请求返回同一条。

BEGIN;

-- 会话状态增加 deleted；删除后既不能恢复控制，也不能被重新激活
ALTER TABLE app.watch_sessions DROP CONSTRAINT IF EXISTS watch_sessions_state_check;
ALTER TABLE app.watch_sessions ADD CONSTRAINT watch_sessions_state_check
    CHECK (state IN ('active', 'ended', 'deleted'));

ALTER TABLE app.watch_sessions DROP CONSTRAINT IF EXISTS watch_sessions_ended_consistency;
ALTER TABLE app.watch_sessions ADD CONSTRAINT watch_sessions_ended_consistency
    CHECK ((state IN ('ended', 'deleted') AND ended_at IS NOT NULL)
        OR (state = 'active' AND ended_at IS NULL));

CREATE TABLE IF NOT EXISTS app.privacy_tombstones (
    object_type     text        NOT NULL CHECK (object_type IN ('watch_session')),
    object_id       text        NOT NULL,
    barrier_version integer     NOT NULL DEFAULT 1,
    reason          text        NOT NULL DEFAULT 'user_deletion',
    created_at      timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (object_type, object_id)
);

COMMENT ON TABLE app.privacy_tombstones IS
    '撤回屏障：声明某对象已被撤回，任何写入、缓存、出站与恢复都必须先查询它';

CREATE TABLE IF NOT EXISTS app.privacy_requests (
    request_id   text        PRIMARY KEY,
    session_id   text        NOT NULL,
    scope        text        NOT NULL CHECK (scope IN ('session')),
    state        text        NOT NULL
        CHECK (state IN ('requested', 'barrier_applied', 'completed')),
    created_at   timestamptz NOT NULL DEFAULT now(),
    completed_at timestamptz NULL,
    CONSTRAINT privacy_requests_completed_consistency
        CHECK ((state = 'completed' AND completed_at IS NOT NULL)
            OR (state <> 'completed'))
);

-- 幂等键：同一会话的同一种删除范围只允许一条请求
CREATE UNIQUE INDEX IF NOT EXISTS privacy_requests_session_scope_uk
    ON app.privacy_requests (session_id, scope);

COMMENT ON TABLE app.privacy_requests IS
    '删除请求状态；用户可见的是范围与结果，不是内部处理细节';

INSERT INTO app.schema_migrations (version, description)
VALUES ('0005', 's4: privacy deletion (tombstones, requests, deleted state)')
ON CONFLICT (version) DO NOTHING;

COMMIT;

-- 0018_delivery_actions.sql —— DA1：投递动作与取消链
--
-- 对应 48 号 §3.3、§6.3、§8 与本变更 design.md：
--   · 一次 deliver 判定产生一条动作，携带建立时的控制版本、事实版本与绝对时效
--   · 四类失效（控制、事实、时效、运行）收敛到同一张表的终态
--   · 只记录呈现意图与版本，不保存观察原文、不保存可重建观看进度的轨迹

BEGIN;

CREATE TABLE IF NOT EXISTS app.delivery_actions (
    action_id          text        PRIMARY KEY,
    session_id         text        NOT NULL REFERENCES app.watch_sessions(session_id) ON DELETE CASCADE,
    match_id           text        NOT NULL,
    decision_record_id bigint      NULL,
    fact_version       integer     NOT NULL CHECK (fact_version >= 0),
    control_version    integer     NOT NULL CHECK (control_version > 0),
    intent             text        NOT NULL CHECK (intent IN
        ('immediate_control','low_disturbance','key_fact','ambience')),
    level              text        NULL CHECK (level IS NULL OR level IN ('F0','F1','F2','F3')),
    state              text        NOT NULL DEFAULT 'queued' CHECK (state IN
        ('queued','delivered','cancelled','replaced','expired','silent')),
    reason_code        text        NULL,
    expires_at         timestamptz NOT NULL,
    delivered_at       timestamptz NULL,
    created_at         timestamptz NOT NULL DEFAULT now(),
    updated_at         timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS delivery_actions_session_idx
    ON app.delivery_actions (session_id, created_at DESC);

CREATE INDEX IF NOT EXISTS delivery_actions_queue_idx
    ON app.delivery_actions (expires_at)
    WHERE state = 'queued';

COMMENT ON TABLE app.delivery_actions IS
    '投递动作：只记呈现意图、版本与终态，不含观察原文与观看进度轨迹';
COMMENT ON COLUMN app.delivery_actions.control_version IS
    '建立时读到的控制版本；送达前与当前值比对，不一致即失效';
COMMENT ON COLUMN app.delivery_actions.fact_version IS
    '建立时的事实版本；事实推进后旧动作必须被替换而不是照发';
COMMENT ON COLUMN app.delivery_actions.reason_code IS
    '终态原因码，用于回答"这条为什么没送达"，不得泛化为系统原因';
COMMENT ON COLUMN app.delivery_actions.decision_record_id IS
    '对应的判定记录标识；不建外键，会话删除后判定记录仍需独立保留';

INSERT INTO app.schema_migrations (version, description)
VALUES ('0018', 'da1: delivery actions and cancellation')
ON CONFLICT (version) DO NOTHING;

COMMIT;

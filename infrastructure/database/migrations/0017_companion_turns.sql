-- 0017_companion_turns.sql —— CP1：陪看回合运行时
--
-- 对应 50 号方案 §3 与施工设计 §4、附录 A：
--   · 一个陪看回合绑定一个本场会话；语音回合（app.voice_turns）与陪看回合是两个对象，
--     采用后新建陪看回合并用 source_voice_turn_id 关联，不复用同一 id 空间
--   · 控制版本直接取 watch_sessions.control_version 的快照值，不新造 control_epoch；
--     门禁比对用实时读到的值，本列只记创建时看到的版本
--   · 不保存回复原文：只存类别、字数与摘要指纹，够复核不够还原
--   · 幂等靠 (session_id, client_nonce) 唯一约束，重复提交返回同一回合

BEGIN;

CREATE TABLE IF NOT EXISTS app.companion_turns (
    turn_id               text        PRIMARY KEY,
    session_id            text        NOT NULL REFERENCES app.watch_sessions(session_id) ON DELETE CASCADE,
    client_nonce          text        NOT NULL,
    origin                text        NOT NULL CHECK (origin IN
        ('user_text','user_voice','allowed_system')),
    state                 text        NOT NULL CHECK (state IN
        ('received','deciding','awaiting_fact','planning','generating',
         'text_ready','presented','rejected','degraded','cancelled')),
    control_version       integer     NOT NULL CHECK (control_version > 0),
    fact_snapshot_version text        NULL,
    source_voice_turn_id  text        NULL REFERENCES app.voice_turns(turn_id) ON DELETE SET NULL,
    input_disposition     text        NOT NULL DEFAULT 'accepted' CHECK (input_disposition IN
        ('accepted','needs_clarification','cancelled','refused')),
    presentation_policy   text        NOT NULL DEFAULT 'text_only' CHECK (presentation_policy IN
        ('text_only','voice_optional','silent','status_only')),
    reply_class           text        NULL,
    reply_chars           integer     NULL CHECK (reply_chars IS NULL OR reply_chars >= 0),
    reply_sha256          text        NULL,
    blocked_reason        text        NULL,
    opened_at             timestamptz NOT NULL DEFAULT now(),
    presented_at          timestamptz NULL,
    updated_at            timestamptz NOT NULL DEFAULT now(),
    UNIQUE (session_id, client_nonce)
);

CREATE INDEX IF NOT EXISTS companion_turns_session_idx
    ON app.companion_turns (session_id, opened_at DESC);

CREATE INDEX IF NOT EXISTS companion_turns_open_idx
    ON app.companion_turns (opened_at)
    WHERE state IN ('received','deciding','planning','generating','text_ready');

COMMENT ON TABLE app.companion_turns IS
    '陪看回合：不保存回复原文，只存类别、字数与摘要指纹，够复核不够还原';
COMMENT ON COLUMN app.companion_turns.control_version IS
    '创建时从 gateway 读到的控制版本快照；门禁比对用实时读到的值';
COMMENT ON COLUMN app.companion_turns.source_voice_turn_id IS
    '文字来自哪次被采用的语音回合；空表示文字输入';
COMMENT ON COLUMN app.companion_turns.reply_sha256 IS
    '回复正文的摘要，用于投诉复核时判断"当时说的是不是这句"，不可还原';

INSERT INTO app.schema_migrations (version, description)
VALUES ('0017', 'cp1: companion turns runtime')
ON CONFLICT (version) DO NOTHING;

COMMIT;

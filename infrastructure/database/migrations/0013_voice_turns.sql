-- 0013_voice_turns.sql —— VP1：语音回合与分段技术摘要
--
-- 对应 49 号方案 §4–§6 与施工设计 §5、§7、附录 A：
--   · 一个语音回合绑定一个本场会话，用户主动开始才有回合
--   · 不存音频字节，不存转写文本；只留状态与分段技术摘要
--   · 分段元数据在封口或取消后由服务清理，回合元数据保留 24 小时
--   · 操作去重靠 (session_id, operation_id) 唯一约束，重复创建返回同一回合

BEGIN;

CREATE TABLE IF NOT EXISTS app.voice_turns (
    turn_id            text        PRIMARY KEY,
    session_id         text        NOT NULL REFERENCES app.watch_sessions(session_id) ON DELETE CASCADE,
    state              text        NOT NULL CHECK (state IN
        ('created','active','sealing','review','uncertain','cancelled','failed','expired')),
    capture_state      text        NOT NULL DEFAULT 'requesting' CHECK (capture_state IN
        ('requesting','preparing','capturing','sealing','review','uncertain','failed')),
    format_version     text        NOT NULL DEFAULT 'v1',
    contract_version   text        NOT NULL DEFAULT '1.4.0',
    asr_mode           text        NOT NULL DEFAULT 'final_fixed' CHECK (asr_mode IN
        ('final_fixed','uncertain','off')),
    operation_id       text        NOT NULL,
    start_operation_id text        NULL,
    seal_operation_id  text        NULL,
    cancel_operation_id text       NULL,
    last_sequence      integer     NOT NULL DEFAULT 0 CHECK (last_sequence >= 0),
    created_at         timestamptz NOT NULL DEFAULT now(),
    expires_at         timestamptz NOT NULL,
    started_at         timestamptz NULL,
    sealed_at          timestamptz NULL,
    cancelled_at       timestamptz NULL,
    UNIQUE (session_id, operation_id)
);

CREATE INDEX IF NOT EXISTS voice_turns_session_idx
    ON app.voice_turns (session_id, created_at DESC);

CREATE INDEX IF NOT EXISTS voice_turns_created_idx
    ON app.voice_turns (created_at);

CREATE TABLE IF NOT EXISTS app.voice_segments (
    turn_id         text        NOT NULL REFERENCES app.voice_turns(turn_id) ON DELETE CASCADE,
    segment_id      text        NOT NULL,
    sequence        integer     NOT NULL CHECK (sequence > 0),
    audio_offset_ms integer     NOT NULL CHECK (audio_offset_ms >= 0),
    duration_ms     integer     NOT NULL CHECK (duration_ms BETWEEN 20 AND 60),
    format_version  text        NOT NULL,
    capture_state   text        NOT NULL,
    received_at     timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (turn_id, segment_id),
    UNIQUE (turn_id, sequence)
);

CREATE INDEX IF NOT EXISTS voice_segments_received_idx
    ON app.voice_segments (received_at);

COMMENT ON TABLE app.voice_turns IS '语音回合元数据；不存音频、不存文本；重复操作按 operation_id 去重';
COMMENT ON TABLE app.voice_segments IS '分段技术摘要（序号、偏移、时长、格式版本）；封口或取消后 60 秒内删除';

-- 0003 的 text_only 注释只约束输出；语音输入不受它影响。
COMMENT ON COLUMN app.watch_sessions.text_only IS '仅文字输出：本版本不播放角色声音；不约束用户语音输入';

INSERT INTO app.schema_migrations (version, description)
VALUES ('0013', 's13: voice turns and segment summaries')
ON CONFLICT (version) DO NOTHING;

COMMIT;

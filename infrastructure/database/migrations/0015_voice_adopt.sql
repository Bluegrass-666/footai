-- 0015_voice_adopt.sql —— P3：记录用户"采用"终稿的时刻
--
-- 对应 openspec 变更 add-voice-transcription 的 2.6（已按决策收窄）：
--   · 采用只留时间戳，不留文字本身（转写文本仍不落库）
--   · 文字提问入口属 50 号，本轮不提交，只记录"用户确认过"
--   · 未采用的回合该列为空

BEGIN;

ALTER TABLE app.voice_turns
    ADD COLUMN IF NOT EXISTS adopted_at timestamptz NULL;

COMMENT ON COLUMN app.voice_turns.adopted_at IS '用户采用终稿的时刻；采用只记录时间，不保存文字';

INSERT INTO app.schema_migrations (version, description)
VALUES ('0015', 's15: record transcript adoption')
ON CONFLICT (version) DO NOTHING;

COMMIT;

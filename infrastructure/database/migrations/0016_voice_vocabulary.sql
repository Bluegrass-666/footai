-- 0016_voice_vocabulary.sql —— P3：记录本场术语表版本
--
-- 对应 openspec 变更 add-voice-transcription 的 3.1 / 3.3：
--   · 术语表由本场对阵与固定术语生成，版本号由词条内容算出
--   · 回合记录词表版本，便于复测时对比"换词表前/后"
--   · 只记版本，不记词表内容本身（词表可从版本重建）

BEGIN;

ALTER TABLE app.voice_turns
    ADD COLUMN IF NOT EXISTS vocabulary_version text NULL;

COMMENT ON COLUMN app.voice_turns.vocabulary_version IS '本回合使用的术语表版本（8 位十六进制），由词条内容算出';

INSERT INTO app.schema_migrations (version, description)
VALUES ('0016', 's16: record session vocabulary version')
ON CONFLICT (version) DO NOTHING;

COMMIT;

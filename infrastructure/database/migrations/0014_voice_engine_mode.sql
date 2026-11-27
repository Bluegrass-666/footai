-- 0014_voice_engine_mode.sql —— P3：允许回合记录使用真实识别引擎
--
-- 对应 openspec 变更 add-voice-transcription 的 2.1：
--   · 回合的 asr_mode 增加 'engine'，表示该回合由本地引擎识别
--   · 保留原有桩取值，降级与测试仍可用
--   · 只放宽取值，不改任何已有行

BEGIN;

ALTER TABLE app.voice_turns DROP CONSTRAINT IF EXISTS voice_turns_asr_mode_check;

ALTER TABLE app.voice_turns
    ADD CONSTRAINT voice_turns_asr_mode_check
    CHECK (asr_mode IN ('final_fixed', 'stub', 'uncertain', 'off', 'engine'));

COMMENT ON COLUMN app.voice_turns.asr_mode IS '识别来源：engine 为本地引擎；其余为桩的不同行为';

INSERT INTO app.schema_migrations (version, description)
VALUES ('0014', 's14: allow engine asr mode')
ON CONFLICT (version) DO NOTHING;

COMMIT;

-- 0003_session_controls.sql —— S3 续：本场控制状态
--
-- 对应 45 号 §5.1「控制版本」与 §8.1「更新安静/文字/动态」：
--   · 控制以 control_version 单调递增，更晚的有效控制覆盖较早指令
--   · 结束后拒绝任何新写入（由服务层在事务内检查 state = 'active'）
--
-- 说明：text_only 默认 true。本版本没有声音输出，"仅文字"是唯一可成立的状态；
-- 服务层会拒绝把它设为 false，并明确告知能力尚未提供，而不是假装支持。

BEGIN;

ALTER TABLE app.watch_sessions
    ADD COLUMN IF NOT EXISTS quiet     boolean NOT NULL DEFAULT true,
    ADD COLUMN IF NOT EXISTS text_only boolean NOT NULL DEFAULT true;

COMMENT ON COLUMN app.watch_sessions.quiet     IS '安静：不主动表达；用户可随时改回';
COMMENT ON COLUMN app.watch_sessions.text_only IS '仅文字：本版本无声音能力，固定为 true';

INSERT INTO app.schema_migrations (version, description)
VALUES ('0003', 's3: session controls (quiet, text_only)')
ON CONFLICT (version) DO NOTHING;

COMMIT;

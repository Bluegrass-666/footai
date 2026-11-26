-- 0004_low_motion.sql —— 低动态控制
--
-- 对应 21 号 §10.2：「容易受动效刺激」的用户需要减少动效选项，
-- 且关闭动效后仍能理解会话状态。
--
-- 说明：本版本的用户端只有页面切换动画，因此该开关的实际效果是
-- 关闭路由过渡动画；文案必须说清作用范围，不能暗示它会影响不存在的舞台。

BEGIN;

ALTER TABLE app.watch_sessions
    ADD COLUMN IF NOT EXISTS low_motion boolean NOT NULL DEFAULT false;

COMMENT ON COLUMN app.watch_sessions.low_motion IS '低动态：关闭页面过渡动画；状态仍以文字表达';

INSERT INTO app.schema_migrations (version, description)
VALUES ('0004', 's3: low_motion control')
ON CONFLICT (version) DO NOTHING;

COMMIT;

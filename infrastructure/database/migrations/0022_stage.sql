-- 0022_stage.sql —— CP5a：舞台可见性
--
-- 对应 52 号施工设计 CP5a 与 `add-stage-visibility` 的 design.md D1/D2：
--   · 每个会话一行舞台配置；关闭状态由会话边界派生，不落库
--   · 只加表，不改既有表

BEGIN;

CREATE TABLE IF NOT EXISTS app.stage_config (
    session_id      text        PRIMARY KEY,
    visibility      text        NOT NULL CHECK (visibility IN ('hidden', 'static', 'compact')),
    version         integer     NOT NULL DEFAULT 1 CHECK (version > 0),
    degraded_reason text        NULL,
    updated_at      timestamptz NOT NULL DEFAULT now()
);

COMMENT ON TABLE app.stage_config IS
    '本场舞台可见性：三档用户选择；closed 由会话结束或删除在读取时派生，不落库';
COMMENT ON COLUMN app.stage_config.version IS
    '可见性版本，每次切换 +1；旧版本写入返回 409';
COMMENT ON COLUMN app.stage_config.degraded_reason IS
    '降级原因类别（shared_display / component_failed 等），不含用户内容';

INSERT INTO app.schema_migrations (version, description)
VALUES ('0022', 'cp5a: stage visibility')
ON CONFLICT (version) DO NOTHING;

COMMIT;

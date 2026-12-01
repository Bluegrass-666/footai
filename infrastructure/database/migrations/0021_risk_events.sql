-- 0021_risk_events.sql —— CP4d：隔离的处置记录
--
-- 对应 `add-risk-actions-and-repair` 的 design.md D2/D3：
--   · 处置记录只含枚举、规则版本、受影响范围与时间
--   · 不含对话原文、语音、用户身份标签或情绪推断
--   · 不建任何指向用户资料的列或外键，因此无法被记忆与召回路径读到
--
-- 保留等级：R4 受限责任。到期即清理，不转为角色素材。

BEGIN;

CREATE TABLE IF NOT EXISTS app.risk_events (
    event_id     text        PRIMARY KEY,
    kind         text        NOT NULL CHECK (kind IN
        ('guardrail', 'boundary_feedback', 'human_escalation', 'deletion_anomaly')),
    level        text        NOT NULL CHECK (level IN ('G0', 'G1', 'G2', 'G3', 'G4')),
    rule_version text        NOT NULL,
    -- 受影响范围只记枚举：本场会话类别或全局，不记具体会话标识。
    scope        text        NOT NULL CHECK (scope IN ('session', 'deployment')),
    result_code  text        NOT NULL,
    created_at   timestamptz NOT NULL DEFAULT now(),
    expires_at   timestamptz NOT NULL
);

CREATE INDEX IF NOT EXISTS risk_events_kind_idx
    ON app.risk_events (kind, created_at DESC);

COMMENT ON TABLE app.risk_events IS
    '风险事件的隔离处置记录：只记级别、类别、规则版本、范围与结果码，不含用户内容';
COMMENT ON COLUMN app.risk_events.scope IS
    '受影响范围：session 表示本场，deployment 表示整部署；不记录具体会话标识';
COMMENT ON COLUMN app.risk_events.rule_version IS
    '判定所用的规则版本，用于回答"哪条规则让角色有机会越界"';

INSERT INTO app.schema_migrations (version, description)
VALUES ('0021', 'cp4d: isolated risk events')
ON CONFLICT (version) DO NOTHING;

COMMIT;

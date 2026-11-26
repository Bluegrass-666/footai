-- 0012_eligibility.sql —— E1：防剧透档位与不可变判定记录
--
-- 对应 48 号 §2.4 / §8 与施工设计 §4–§7：
--   · 档位是会话控制属性，默认严格保护
--   · 每次资格判定留一条不可变摘要，能回答"为什么当时没说"
--   · 记录不含用户观察原文，也不含可重建观看进度的轨迹
--   · 记录不建外键：会话删除后仍要能解释当时的判断

BEGIN;

ALTER TABLE app.watch_sessions
    ADD COLUMN IF NOT EXISTS spoiler_mode text NOT NULL DEFAULT 'strict'
        CHECK (spoiler_mode IN ('strict', 'balanced', 'fast'));

CREATE TABLE IF NOT EXISTS app.decision_record (
    record_id       bigserial   PRIMARY KEY,
    session_id      text        NOT NULL,
    match_id        text        NOT NULL,
    fact_version    integer     NOT NULL,
    control_version integer     NOT NULL,
    spoiler_mode    text        NOT NULL CHECK (spoiler_mode IN ('strict', 'balanced', 'fast')),
    frontier_at     timestamptz NULL,
    frontier_source text        NOT NULL CHECK (frontier_source IN ('explicit_observation', 'session_default', 'unknown')),
    decision        text        NOT NULL CHECK (decision IN ('deliver', 'hold', 'silent', 'replace', 'cancel', 'need_user_confirmation')),
    reason_code     text        NOT NULL,
    expires_at      timestamptz NOT NULL,
    created_at      timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS decision_record_session_idx
    ON app.decision_record (session_id, created_at DESC);

COMMIT;

-- 0023_operator_console.sql —— 54 导播台：名册、场次运营状态、草稿、审计、幂等
--
-- 对应 54 号施工设计 §4 与附录 A：
--   · 运营责任域四张表；事实仍只写 app.fact_ledger_entries
--   · 草稿是可变对象（revision 乐观锁），不是事实，不投影不发事件
--   · 审计只追加；幂等记录按 7 天窗口清理
--   · 同一目标最多一条更正、一条撤回（部分唯一索引）
--
-- 幂等：全部使用 IF NOT EXISTS；重复执行不报错。

BEGIN;

CREATE TABLE IF NOT EXISTS app.operator_match_state (
    match_id     text PRIMARY KEY REFERENCES app.matches(match_id),
    state        text NOT NULL
        CHECK (state IN ('preparing', 'running', 'collecting', 'closed')),
    close_reason text NULL
        CHECK (close_reason IN ('collected', 'cancelled')),
    version      integer NOT NULL DEFAULT 1 CHECK (version > 0),
    updated_by   text NOT NULL,
    updated_at   timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT operator_match_closed_reason
        CHECK ((state = 'closed' AND close_reason IS NOT NULL)
            OR (state <> 'closed' AND close_reason IS NULL))
);

COMMENT ON TABLE app.operator_match_state IS
    '场次运营阶段；与 matches.status（赛程状态）分离；缺行视为 preparing';

CREATE TABLE IF NOT EXISTS app.operator_drafts (
    draft_id           text PRIMARY KEY,
    match_id           text NOT NULL REFERENCES app.matches(match_id),
    candidate_entry_id text NOT NULL REFERENCES app.fact_ledger_entries(entry_id),
    kind               text NOT NULL
        CHECK (kind IN ('goal', 'stage', 'end', 'correction')),
    match_time         text NULL,
    source_class       text NOT NULL,
    status             text NOT NULL
        CHECK (status IN ('draft', 'awaiting_review', 'waiting', 'published', 'abandoned')),
    based_on_snapshot_version integer NULL,
    reason_summary     text NOT NULL,
    created_by         text NOT NULL,
    created_role       text NOT NULL,
    revision           integer NOT NULL DEFAULT 1 CHECK (revision > 0),
    client_draft_id    text NOT NULL,
    operation_key      text NOT NULL,
    created_at         timestamptz NOT NULL DEFAULT now(),
    updated_at         timestamptz NOT NULL DEFAULT now(),
    UNIQUE (match_id, client_draft_id)
);

CREATE INDEX IF NOT EXISTS operator_drafts_queue_idx
    ON app.operator_drafts (match_id, status, updated_at);

COMMENT ON TABLE app.operator_drafts IS
    '运营整理对象；不是事实，不投影不发事件；发布时才向账本追加 confirmed';

CREATE TABLE IF NOT EXISTS app.operator_audit (
    audit_id        text PRIMARY KEY,
    action          text NOT NULL CHECK (action IN
        ('match.state', 'draft.create', 'draft.submit', 'draft.abandon',
         'review.publish', 'review.wait', 'review.return', 'review.reject',
         'fact.correct', 'fact.retract')),
    operator_id     text NOT NULL,
    operator_role   text NOT NULL,
    match_id        text NOT NULL,
    object_type     text NOT NULL CHECK (object_type IN ('match', 'draft', 'fact')),
    object_id       text NOT NULL,
    object_revision integer NULL,
    reason_category text NOT NULL CHECK (reason_category IN
        ('source_confirmed', 'conflict', 'safety', 'stale', 'permission')),
    impact_scope    text NOT NULL CHECK (impact_scope IN
        ('facts', 'planned_presentation', 'global_safety')),
    result          text NOT NULL CHECK (result IN
        ('executed', 'duplicate', 'rejected', 'needs_review')),
    operation_key   text NOT NULL,
    created_at      timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS operator_audit_match_idx
    ON app.operator_audit (match_id, created_at);
CREATE INDEX IF NOT EXISTS operator_audit_object_idx
    ON app.operator_audit (object_id, created_at);

COMMENT ON TABLE app.operator_audit IS
    '只追加的最小责任线索；不更新、不删除；不提供跨人聚合';

CREATE TABLE IF NOT EXISTS app.operator_idempotency (
    operation_key  text PRIMARY KEY,
    scope          text NOT NULL,
    operator_id    text NOT NULL,
    request_digest text NOT NULL,
    status_code    integer NOT NULL,
    response_body  jsonb NOT NULL,
    created_at     timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS operator_idempotency_created_idx
    ON app.operator_idempotency (created_at);

COMMENT ON TABLE app.operator_idempotency IS
    '操作键到首次响应；7 天窗口，过期按新请求处理';

-- 效果侧：同一目标最多一条更正、一条撤回
CREATE UNIQUE INDEX IF NOT EXISTS fact_ledger_replacement_uk
    ON app.fact_ledger_entries (related_entry_id, entry_type)
    WHERE related_entry_id IS NOT NULL
      AND entry_type IN ('corrected', 'retracted');

COMMIT;

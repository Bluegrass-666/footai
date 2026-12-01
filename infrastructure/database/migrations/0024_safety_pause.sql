-- 0024_safety_pause.sql —— 安全暂停：三项独立开关、场次/全局范围、两步恢复
--
-- 对应 add-safety-pause 设计 §2/§3：
--   · 每个作用域 + 目标最多一条未解除记录
--   · 场次级与全局级各一个版本计数器；有效版本为两者之和
--   · 紧急暂停允许先写 active，理由与恢复在后续操作补齐
--
-- 幂等：IF NOT EXISTS + ON CONFLICT；重复执行不报错。

BEGIN;

CREATE TABLE IF NOT EXISTS app.operator_safety_pause (
    pause_id            text PRIMARY KEY,
    scope               text NOT NULL CHECK (scope IN ('match', 'global')),
    match_id            text NULL REFERENCES app.matches(match_id),
    target              text NOT NULL CHECK (target IN ('voice', 'action', 'proactive')),
    status              text NOT NULL
        CHECK (status IN ('active', 'release_pending', 'released')),
    reason_category     text NOT NULL
        CHECK (reason_category IN ('source_confirmed', 'conflict', 'safety', 'stale', 'permission')),
    reason_text         text NULL,
    reason_due_at       timestamptz NOT NULL,
    reason_ok           boolean NOT NULL DEFAULT false,
    started_by          text NOT NULL,
    started_at          timestamptz NOT NULL DEFAULT now(),
    release_requested_by text NULL,
    release_requested_at timestamptz NULL,
    release_confirmed_by text NULL,
    release_confirmed_at timestamptz NULL,
    version             integer NOT NULL DEFAULT 1 CHECK (version > 0),
    operation_key       text NOT NULL,
    CONSTRAINT safety_pause_scope_match
        CHECK ((scope = 'match' AND match_id IS NOT NULL)
            OR (scope = 'global' AND match_id IS NULL)),
    CONSTRAINT safety_pause_release_consistency
        CHECK (status <> 'released'
            OR (release_confirmed_by IS NOT NULL AND reason_ok))
);

-- 同一作用域 + 目标最多一条未解除记录
CREATE UNIQUE INDEX IF NOT EXISTS safety_pause_active_uk
    ON app.operator_safety_pause (scope, coalesce(match_id, ''), target)
    WHERE status <> 'released';

CREATE INDEX IF NOT EXISTS safety_pause_match_idx
    ON app.operator_safety_pause (match_id, status, target);

COMMENT ON TABLE app.operator_safety_pause IS
    '安全暂停；不是用户控制，也不能覆盖用户安静/仅文字/结束';

CREATE TABLE IF NOT EXISTS app.operator_safety_version (
    scope    text NOT NULL CHECK (scope IN ('match', 'global')),
    match_id text NOT NULL DEFAULT '',
    version  bigint NOT NULL DEFAULT 0 CHECK (version >= 0),
    PRIMARY KEY (scope, match_id)
);

COMMENT ON TABLE app.operator_safety_version IS
    '场次级与全局级暂停版本计数器；有效安全版本为两者之和';

-- 审计动作白名单增加安全暂停四类
ALTER TABLE app.operator_audit DROP CONSTRAINT IF EXISTS operator_audit_action_check;
ALTER TABLE app.operator_audit ADD CONSTRAINT operator_audit_action_check
    CHECK (action IN
        ('match.state', 'draft.create', 'draft.submit', 'draft.abandon',
         'review.publish', 'review.wait', 'review.return', 'review.reject',
         'fact.correct', 'fact.retract',
         'safety.pause', 'safety.reason', 'safety.release_request', 'safety.release_confirm'));

COMMIT;

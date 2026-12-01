-- 0019_relationship_consent.sql —— CP4a：关系许可与记忆对象的扩展字段
--
-- 对应 51 号 §3（许可）、§4（记忆）与 `add-relationship-state-and-consent` 的 design.md D5：
--   · authorization_grants 已是许可卡的形状（主体 / 动作 / 对象 / 范围 / 到期 / 撤回 / 来源），
--     补 purpose_version 与 notice_version，让"用户当时看到的是哪版说明"可追溯
--   · preferences 承载表达偏好与观赛偏好，补队伍、术语解释与到期
--   · 关系状态不建表：它由生效许可与未到期对象派生
--
-- 只做扩展：不删列、不改写既有行、不补业务默认值。
-- 既有授权行的 purpose_version / notice_version 保持 NULL，表示"早于许可卡时代"，
-- 不参与许可卡列表与状态派生，也不被回填成任何版本号。

BEGIN;

-- ---------------------------------------------------------------------------
-- 1. 许可卡字段
-- ---------------------------------------------------------------------------
ALTER TABLE app.authorization_grants
    ADD COLUMN IF NOT EXISTS purpose_version integer NULL,
    ADD COLUMN IF NOT EXISTS notice_version  text    NULL,
    ADD COLUMN IF NOT EXISTS state text NULL
        CHECK (state IS NULL OR state IN ('granted', 'paused', 'revoked'));

COMMENT ON COLUMN app.authorization_grants.purpose_version IS
    '许可卡用途的版本序号；NULL 表示该行早于许可卡（不作为卡使用）';
COMMENT ON COLUMN app.authorization_grants.notice_version IS
    '用户作出选择时看到的说明版本，如 consent-v1；NULL 同上';
COMMENT ON COLUMN app.authorization_grants.state IS
    '许可卡状态：granted / paused / revoked；NULL 表示该行早于许可卡，不参与派生';

-- ---------------------------------------------------------------------------
-- 2. 记忆对象字段（表达偏好 / 观赛偏好）
-- ---------------------------------------------------------------------------
ALTER TABLE app.preferences
    ADD COLUMN IF NOT EXISTS team_id        text        NULL,
    ADD COLUMN IF NOT EXISTS explains_terms boolean     NULL,
    ADD COLUMN IF NOT EXISTS expires_at     timestamptz NULL;

COMMENT ON COLUMN app.preferences.team_id IS
    '观赛偏好里的主队标识；仅 kind = team_preference 时填写';
COMMENT ON COLUMN app.preferences.explains_terms IS
    '是否希望解释术语；仅 kind = explains_terms 时填写';
COMMENT ON COLUMN app.preferences.expires_at IS
    '用户选择的到期时刻；NULL 表示尚未选择，读取时标记为需复核，不回填默认期限';

-- 允许这两类观赛偏好进入受支持集合；旧集合是新集合的子集，既有行全部合法。
ALTER TABLE app.preferences DROP CONSTRAINT IF EXISTS preferences_kind_check;
ALTER TABLE app.preferences ADD CONSTRAINT preferences_kind_check
    CHECK (kind IN ('info_density', 'sound_mode', 'low_motion_default', 'quiet_default',
                    'team_preference', 'explains_terms'));

-- ---------------------------------------------------------------------------
-- 3. 查询路径：许可卡的生效集合与到期复核
-- ---------------------------------------------------------------------------
CREATE INDEX IF NOT EXISTS authorization_grants_consent_idx
    ON app.authorization_grants (subject_id, action)
    WHERE revoked_at IS NULL;

CREATE INDEX IF NOT EXISTS preferences_expiry_idx
    ON app.preferences (subject_id, expires_at)
    WHERE state = 'active';

INSERT INTO app.schema_migrations (version, description)
VALUES ('0019', 'cp4a: relationship consent and memory object fields')
ON CONFLICT (version) DO NOTHING;

COMMIT;

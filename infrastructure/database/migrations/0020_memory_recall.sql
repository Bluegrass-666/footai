-- 0020_memory_recall.sql —— CP4b：召回查询路径的索引
--
-- 对应 `add-memory-recall-and-deletion-barrier` 的 design.md D1/D2：
--   · 召回只查本人、未删除、未暂停的对象；这是唯一新增的查询路径
--   · 不新增表、不改写既有行
--
-- preferences 已有 (subject_id, state) 与 (subject_id, expires_at) 索引；
-- shared_records 只有主键，召回按 (subject_id, state) 过滤，故补一个索引。

BEGIN;

CREATE INDEX IF NOT EXISTS shared_records_subject_state_idx
    ON app.shared_records (subject_id, state);

COMMENT ON INDEX app.shared_records_subject_state_idx IS
    'CP4b 召回查询路径：本人未删除的共同记录';

INSERT INTO app.schema_migrations (version, description)
VALUES ('0020', 'cp4b: recall query index')
ON CONFLICT (version) DO NOTHING;

COMMIT;

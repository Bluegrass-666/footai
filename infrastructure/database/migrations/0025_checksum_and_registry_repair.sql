-- 0025_checksum_and_registry_repair.sql —— 迁移登记：校验和列与历史行补登
-- @domain:        隐私与恢复域
-- @retention:     R5
-- @purpose:       让迁移登记表能回答"哪些版本已应用、应用时的文件哈希"，并补齐 0012/0023/0024 的登记缺口
-- @data-impact:   app.schema_migrations 新增可空 checksum 列；插入三条历史版本登记行；不触碰任何业务表
-- @compat:        只扩展：新列可空、插入用 ON CONFLICT DO NOTHING，既有行为的不变；双写与回填不适用（无旧读路径）
-- @rollback:      失败时停在 0025 之前的兼容状态：运行器退回全量重放，已写入的登记行保留不删
-- @deletion:      不新增用户资料类别；登记行只含版本号、短描述与文件哈希，不含任何用户内容
-- @verify:        DB1 元数据检查；DB4 运行器两遍（第二遍 applied=0）与校验和不符拒绝

-- 只做三件事：加校验和列、补登历史版本、登记自己。
-- 不改写 0001–0024：旧库不会重放它们，改文件既无效也违反基线约定。

BEGIN;

ALTER TABLE app.schema_migrations
    ADD COLUMN IF NOT EXISTS checksum text;

INSERT INTO app.schema_migrations (version, description)
VALUES ('0012', 'e1: spoiler eligibility and immutable decision record')
ON CONFLICT (version) DO NOTHING;

INSERT INTO app.schema_migrations (version, description)
VALUES ('0023', 'oc: operator console (match state, drafts, audit, idempotency)')
ON CONFLICT (version) DO NOTHING;

INSERT INTO app.schema_migrations (version, description)
VALUES ('0024', 'sp: safety pause (switches, scope, two-step resume)')
ON CONFLICT (version) DO NOTHING;

INSERT INTO app.schema_migrations (version, description)
VALUES ('0025', 'db1: migration registry checksum and historical repair')
ON CONFLICT (version) DO NOTHING;

COMMIT;

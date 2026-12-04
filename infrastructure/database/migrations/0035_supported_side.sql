-- 0035_supported_side.sql —— 会话增加「我的主队」属性
-- @domain:        身份与会话域
-- @retention:     R1（本场：随会话生命周期，删除本场即失效）
-- @purpose:       让用户在本场选定自己支持的球队，角色可据此偏袒语气；
--                 不参与事实判定，不写用户资料，不跨场记忆
-- @data-impact:   app.watch_sessions 增加 supported_side 列（home/away/NULL）
-- @compat:        只加可空列：既有会话读出 NULL（未选），旧代码忽略该列仍可运行
-- @rollback:      DROP COLUMN 即可回退；旧代码不读取该列
-- @deletion:      随会话行删除而消失；删除后不再被任何读取路径返回
-- @verify:        check-migrations.ps1；连续执行两遍；既有行读出 NULL

BEGIN;

ALTER TABLE app.watch_sessions
    ADD COLUMN IF NOT EXISTS supported_side text NULL
        CHECK (supported_side IN ('home', 'away'));

COMMENT ON COLUMN app.watch_sessions.supported_side IS
    '本场「我的主队」：home/away，未选为 NULL；只在本场生效';

INSERT INTO app.schema_migrations (version, description)
VALUES ('0035', 'supported side: per-session team preference')
ON CONFLICT (version) DO NOTHING;

COMMIT;

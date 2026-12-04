-- 0033_stage_character.sql —— 舞台配置增加本场当前角色
-- @domain:        陪看运行域
-- @retention:     R1（本场：随会话生命周期，删除本场后不再读取）
-- @purpose:       让本场可以切换虚拟人物（兔子、荔小枝、黑小松），
--                 角色只在本场生效，不写入用户资料或跨场偏好
-- @data-impact:   app.stage_config 增加 character_id 列，默认 'rabbit'
-- @compat:        只加列并给默认值：既有行自动取 'rabbit'，旧代码忽略该列仍可读写
-- @rollback:      旧代码忽略该列即可回到单角色；列保留不影响读写
-- @deletion:      随会话一并失效；读取先查 watch_sessions，删除后不再返回角色
-- @verify:        check-migrations.ps1；连续执行两遍；既有行读出 'rabbit'

BEGIN;

ALTER TABLE app.stage_config
    ADD COLUMN IF NOT EXISTS character_id text NOT NULL DEFAULT 'rabbit';

COMMENT ON COLUMN app.stage_config.character_id IS
    '本场当前角色 id，取值由 director 的静态角色目录校验；不写用户资料';

INSERT INTO app.schema_migrations (version, description)
VALUES ('0033', 'stage character: per-session character id')
ON CONFLICT (version) DO NOTHING;

COMMIT;

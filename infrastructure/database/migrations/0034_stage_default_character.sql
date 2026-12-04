-- 0034_stage_default_character.sql —— 舞台默认角色改为荔小枝
-- @domain:        陪看运行域
-- @retention:     R1（本场：随会话生命周期）
-- @purpose:       新会话默认展示用户原创角色「荔小枝」；兔子保留为可切换角色
--                 与加载失败时的备用画面
-- @data-impact:   只改 app.stage_config.character_id 的列默认值：'rabbit' → 'lixiaozhi'
-- @compat:        既有行保持原值（用户已选角色不被改写）；只影响之后不带该列的插入
-- @rollback:      ALTER COLUMN ... SET DEFAULT 'rabbit' 即可回退，无需改数据
-- @deletion:      不涉及删除路径
-- @verify:        check-migrations.ps1；连续执行两遍；既有行不变、新行取 'lixiaozhi'

BEGIN;

ALTER TABLE app.stage_config
    ALTER COLUMN character_id SET DEFAULT 'lixiaozhi';

INSERT INTO app.schema_migrations (version, description)
VALUES ('0034', 'stage default character: lixiaozhi')
ON CONFLICT (version) DO NOTHING;

COMMIT;

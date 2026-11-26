-- 0001_init.sql —— S1 结构初始化
--
-- 只做三件事：建 schema、建迁移登记表、建删除墓碑的最小位置说明占位。
-- 业务表一律等 S3 之后，且必须先有契约（56号 §3、44号 §5.4）。
--
-- 禁止在本文件及任何迁移中：
--   · 写入真实比赛、真实用户或研究材料
--   · 以「方便回填」为由引入未获许可的资料

BEGIN;

CREATE SCHEMA IF NOT EXISTS app;

CREATE TABLE IF NOT EXISTS app.schema_migrations (
    version      text        PRIMARY KEY,
    description  text        NOT NULL,
    applied_at   timestamptz NOT NULL DEFAULT now()
);

INSERT INTO app.schema_migrations (version, description)
VALUES ('0001', 'init: schema app + migration registry')
ON CONFLICT (version) DO NOTHING;

COMMENT ON SCHEMA app IS 'football-companion 事务数据；六个持久化域在 S3 后按域建表';

COMMIT;

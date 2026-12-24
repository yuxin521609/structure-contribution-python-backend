-- 在 PostgreSQL 管理员账号下执行一次，连接到 postgres 数据库。
-- 请先将密码替换为内网密码，执行后不要把真实密码提交到 Git。
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'structure_contribution_app') THEN
        CREATE ROLE structure_contribution_app LOGIN PASSWORD 'REPLACE_WITH_STRONG_PASSWORD';
    END IF;
END;
$$;

SELECT 'CREATE DATABASE structure_contribution OWNER structure_contribution_app'
WHERE NOT EXISTS (SELECT 1 FROM pg_database WHERE datname = 'structure_contribution')\gexec

GRANT CONNECT ON DATABASE structure_contribution TO structure_contribution_app;

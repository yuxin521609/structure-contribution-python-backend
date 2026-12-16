-- 在服务器 PostgreSQL 管理员账号下执行一次。
-- 密码请替换为随机强密码，不要提交真实密码到 Git。
CREATE ROLE structure_app LOGIN PASSWORD 'REPLACE_WITH_STRONG_PASSWORD';
CREATE DATABASE structure_contribution OWNER structure_app;
GRANT ALL PRIVILEGES ON DATABASE structure_contribution TO structure_app;

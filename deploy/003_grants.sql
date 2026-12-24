-- 连接到 structure_contribution 后执行。
-- structure_contribution_app 是部署账号，也是 install.sql 的执行账号。
GRANT USAGE ON SCHEMA power_analysis TO structure_contribution_app;
GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA power_analysis TO structure_contribution_app;
GRANT USAGE, SELECT, UPDATE ON ALL SEQUENCES IN SCHEMA power_analysis TO structure_contribution_app;
ALTER DEFAULT PRIVILEGES FOR ROLE structure_contribution_app IN SCHEMA power_analysis
    GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO structure_contribution_app;
ALTER DEFAULT PRIVILEGES FOR ROLE structure_contribution_app IN SCHEMA power_analysis
    GRANT USAGE, SELECT, UPDATE ON SEQUENCES TO structure_contribution_app;

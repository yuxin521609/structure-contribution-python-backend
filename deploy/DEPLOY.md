# 服务器部署准备

当前知识库服务器已经使用 Nginx、PostgreSQL 和 systemd。本项目按独立服务部署：

- 后端监听 `127.0.0.1:8000`
- 外部接口前缀 `/api/structure/`
- PostgreSQL 数据库 `structure_contribution`
- 数据库用户 `structure_app`
- Redis 使用 DB `1`，不与其它项目共用 key

## 首次部署顺序

1. 在服务器 PostgreSQL 管理员账号执行 `postgres-init.sql`，替换强密码。
2. 将 `.env.production.example` 复制为服务器专用环境文件，填写 `DATABASE_URL` 和真实前端域名。
3. 上传后端代码到 `/opt/structure-contribution-python-backend`，创建 `.venv` 并安装：

   ```bash
   python3.12 -m venv .venv
   .venv/bin/pip install -e .
   ```

4. 将环境文件放到 `/etc/structure-contribution/structure-contribution.env`，权限设为仅服务用户可读。
5. 安装 `structure-contribution.service`，执行 `systemctl daemon-reload`、`systemctl enable --now structure-contribution`。
6. 把 `nginx-structure-contribution.conf` 的 location 合并到现有 HTTPS server 块，执行 `nginx -t && systemctl reload nginx`。
7. 检查 `GET https://120.46.206.202/api/structure/health` 和 `GET https://120.46.206.202/api/structure/health/ready`；后者会实际执行数据库连通性检查。

数据库迁移脚本准备好后，再执行 Alembic migration。当前尚未创建业务表，因此部署阶段只验证服务和数据库连接配置，不导入正式数据。

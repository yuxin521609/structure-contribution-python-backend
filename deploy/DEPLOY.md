# 服务器部署准备

当前知识库服务器已经使用 Nginx、PostgreSQL 和 systemd。本项目按独立服务部署：

- 后端监听 `127.0.0.1:8000`
- 外部接口前缀 `/api/structure/`
- PostgreSQL 数据库 `structure_contribution`
- 数据库用户 `structure_contribution_app`
- Redis 使用 DB `1`，不与其它项目共用 key

## 首次部署顺序

1. 在服务器 PostgreSQL 管理员账号连接 `postgres` 数据库后执行 `postgres-init.sql`，替换强密码。
2. 使用 `structure_contribution_app` 连接 `structure_contribution` 数据库，执行 `deploy/install.sql`。该脚本创建 schema、表、索引、139 行业字典、27 个省级/经营区域和 290 个市级字典，不写入模拟事实数据。
3. 将 `.env.production.example` 复制为服务器专用环境文件，填写 `DATABASE_URL`、内网前端地址和随机 `IMPORT_API_KEY`。前端生产构建使用同一个 `VITE_IMPORT_API_KEY`，或者由内网反向代理注入 `X-Import-Key`。
4. 上传后端代码到 `/opt/structure-contribution-python-backend`，创建 `.venv` 并安装：

   ```bash
   python3.12 -m venv .venv
   .venv/bin/pip install -e .
   ```

5. 将环境文件放到 `/etc/structure-contribution/structure-contribution.env`，权限设为仅服务用户可读。
6. 安装 `structure-contribution.service`，执行 `systemctl daemon-reload`、`systemctl enable --now structure-contribution`。
7. 把 `nginx-structure-contribution.conf` 的 location 合并到现有 HTTPS server 块，执行 `nginx -t && systemctl reload nginx`。
8. 检查 `GET https://内网地址/api/structure/health` 和 `GET https://内网地址/api/structure/health/ready`；后者会实际执行数据库连通性检查。

首次安装使用 `install.sql`。后续结构变更按 `007_integrity_upgrade.sql`、`008_industry_display_names.sql`、`009_load_aggregation_metadata.sql` 这样的顺序脚本执行，并在变更前备份数据库。正式事实数据通过前端导入或受控 API 导入，不直接写事实表。

建议在结构变更和批量导入前保留备份：

```bash
pg_dump --format=custom --file=structure_contribution_$(date +%F_%H%M%S).dump structure_contribution
```

恢复时使用 `pg_restore --clean --if-exists`，先停后端服务，恢复完成后再执行 `deploy/verify.sql`。

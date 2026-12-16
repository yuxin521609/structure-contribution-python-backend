# 结构贡献分析后端

FastAPI + SQLAlchemy + Alembic 后端独立工程。当前仅提供配置、健康检查、数据库连接入口和业务模块占位，不包含计算业务。

## 启动

```powershell
python -m venv .venv
.\.venv\Scripts\Activate.ps1
python -m pip install -e ".[dev]"
uvicorn app.main:app --reload --host 0.0.0.0 --port 8000
```

健康检查：`GET /api/health`

生产部署文件在 `deploy/`：systemd 服务、Nginx 反代片段、独立 PostgreSQL 建库脚本和部署顺序说明。生产环境使用独立的 `structure_contribution` 数据库，不复用知识库数据库。

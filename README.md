# 结构贡献分析后端

FastAPI + SQLAlchemy + Alembic 后端独立工程。当前已接入第一版业务接口，数据库使用独立的 `structure_contribution` 库和 `power_analysis` schema。

## 启动

```powershell
python -m venv .venv
.\.venv\Scripts\Activate.ps1
python -m pip install -e ".[dev]"
uvicorn app.main:app --reload --host 0.0.0.0 --port 8000
```

健康检查：`GET /api/health`、`GET /api/health/ready`

## 当前接口

- `GET /api/dictionaries/regions`：顶级地区字典；传 `parent_code` 可查询指定地区的下级城市字典
- `GET /api/dictionaries/industries`：139 行业产业字典
- `GET /api/dictionaries/metrics`：指标字典
- `GET /api/periods?granularity=month&anchor=2026-12-01`：周期和同比范围
- `GET /api/analysis?metric=energy&dimension=industry&granularity=month&anchor=2026-12-01`：真实数据库分析结果
- `POST /api/dataset/import`：Excel/CSV 全量校验导入，失败整批拒绝
- `GET /api/dataset/batches`：导入批次记录
- `POST /api/analysis/preview`：原有演示接口，保留用于前端占位

当前已验证：12 月 16 日运行时，月周期自动截止到 12 月 15 日，并与去年 12 月 1—15 日比较。

开发联调地区数据：`deploy/seed-demo-regions.sql` 会写入国网经营区、27 个省级/经营区域节点，以及 2025/2026 年 10 月和 12 月的模拟用电量、15 分钟负荷数据；`deploy/seed-prototype-cities.sql` 从单文件原型的固定 `CITY_MAP` 写入 290 个市级节点；`deploy/seed-prototype-city-facts.sql` 写入对应的市级模拟事实数据。脚本只用于开发和验收联调，不代表真实业务数据。

生产部署文件在 `deploy/`：`postgres-init.sql` 创建数据库账号和数据库，`install.sql` 创建 schema、业务表、索引、行业字典和基础地区字典，另外提供 systemd 服务、Nginx 反代片段和部署顺序说明。生产环境使用独立的 `structure_contribution` 数据库，不复用知识库数据库。事实数据通过导入接口写入，不在初始化脚本中写入模拟数据。

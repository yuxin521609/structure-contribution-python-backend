from typing import ClassVar

from sqlalchemy import text
from sqlalchemy.ext.asyncio import AsyncSession


class DictionaryService:
    QUERIES: ClassVar[dict[str, str]] = {
        "regions": """
            SELECT region_code, region_name, short_name, region_type, parent_region_code,
                   admin_code, is_custom, hierarchy_level, sort_order, active
            FROM power_analysis.dim_region WHERE active
            ORDER BY hierarchy_level, sort_order, region_code
        """,
        "industries": """
            SELECT industry_code, source_no, industry_group, industry_group_code,
                   industry_name, node_type, level_type, parent_code, sector_code, major_code,
                   selectable, aggregatable,
                   direct_input_allowed, sort_order, active
            FROM power_analysis.dim_industry WHERE active
            ORDER BY sort_order, industry_code
        """,
        "metrics": """
            SELECT metric_type, metric_name, aggregation_type, default_unit,
                   requires_time_point, active
            FROM power_analysis.dim_metric WHERE active ORDER BY metric_type
        """,
    }

    async def list(self, session: AsyncSession, kind: str, parent_code: str | None = None) -> list[dict]:
        if kind not in self.QUERIES:
            raise ValueError("字典类型不存在")
        query = self.QUERIES[kind]
        params = {}
        if kind == "regions" and parent_code:
            query = query.replace("FROM power_analysis.dim_region WHERE active", "FROM power_analysis.dim_region WHERE active AND parent_region_code=:parent_code")
            params["parent_code"] = parent_code
        result = await session.execute(text(query), params)
        return [dict(row) for row in result.mappings().all()]

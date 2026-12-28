from decimal import Decimal
from typing import Any

from sqlalchemy import text
from sqlalchemy.ext.asyncio import AsyncSession

from app.modules.common.periods import PeriodSet


def _rate(change: Decimal, base: Decimal) -> Decimal | None:
    return None if base == 0 else change / base * 100


class AnalysisService:
    async def _available_fact_codes(self, session: AsyncSession, metric: str, periods: PeriodSet, codes: list[str], column: str) -> list[str]:
        if not codes:
            return []
        table = "fact_daily_energy" if metric == "energy" else "fact_load_15m"
        result = await session.execute(text(f"""
            SELECT DISTINCT {column}
            FROM power_analysis.{table}
            WHERE {column} = ANY(:codes)
              AND stat_date BETWEEN :start_date AND :end_date
        """), {
            "codes": codes,
            "start_date": min(periods.current.start, periods.compare.start, periods.previous.start, periods.previous_compare.start),
            "end_date": max(periods.current.end, periods.compare.end, periods.previous.end, periods.previous_compare.end),
        })
        return list(result.scalars())

    async def _scope(self, session: AsyncSession, table: str, code: str | None, column: str) -> list[str] | None:
        if not code:
            return None
        if table == "dim_industry":
            sql = """
                WITH RECURSIVE tree AS (
                    SELECT industry_code AS code FROM power_analysis.dim_industry WHERE industry_code=:code AND active
                    UNION ALL
                    SELECT child.industry_code FROM power_analysis.dim_industry child JOIN tree parent ON child.parent_code=parent.code
                    WHERE child.active
                ) SELECT code FROM tree
            """
        else:
            sql = """
                WITH RECURSIVE tree AS (
                    SELECT region_code AS code FROM power_analysis.dim_region WHERE region_code=:code AND active
                    UNION ALL
                    SELECT child.region_code FROM power_analysis.dim_region child JOIN tree parent ON child.parent_region_code=parent.code
                    WHERE child.active
                ) SELECT code FROM tree
            """
        result = await session.execute(text(sql), {"code": code})
        values = [row[0] for row in result.all()]
        if not values:
            raise ValueError("地区或行业编码不存在、已停用或没有下级数据")
        return values

    async def _cross_codes(self, session: AsyncSession, region_code: str | None, industry_code: str | None) -> tuple[list[str], list[str], str, list[str], list[str], str]:
        if region_code:
            children = await session.execute(text("SELECT region_code FROM power_analysis.dim_region WHERE active AND parent_region_code=:code ORDER BY sort_order, region_code"), {"code": region_code})
            regions = list(children.scalars()) or [region_code]
            scoped_regions = regions
            region_group_expr = "f.region_code"
        else:
            result = await session.execute(text("SELECT region_code FROM power_analysis.dim_region WHERE active AND hierarchy_level=1 ORDER BY sort_order, region_code"))
            regions = list(result.scalars())
            # 一级地区就是全国分析的拆解节点；不能按 parent_region_code
            # 归到 NATIONAL，否则交叉定位会把所有省份合成一行。
            scoped_regions = regions
            region_group_expr = "f.region_code"
        if not regions or not scoped_regions:
            raise ValueError("没有可用于交叉定位的地区")

        if industry_code:
            industries = await self._scope(session, "dim_industry", industry_code, "industry_code") or []
            level_result = await session.execute(text("SELECT level_type FROM power_analysis.dim_industry WHERE industry_code=:code AND active"), {"code": industry_code})
            level = level_result.scalar_one_or_none()
            group_expr = "industry_code" if level in {"major", "detail"} else "major_code"
            if group_expr == "major_code":
                group_result = await session.execute(text("SELECT DISTINCT major_code FROM power_analysis.dim_industry WHERE industry_code = ANY(:codes) AND active AND major_code IS NOT NULL"), {"codes": industries})
                group_codes = list(group_result.scalars())
            else:
                group_codes = [industry_code]
        else:
            # 原型的交叉定位按四个产业展示列；行业 11 大类在“按行业”拆解模块展示。
            group_codes = ["IND_003", "IND_004", "IND_005", "IND_006"]
            industries = group_codes
            group_expr = "industry_code"
        if not group_codes:
            raise ValueError("没有可用于交叉定位的行业")
        return regions, scoped_regions, region_group_expr, industries, group_codes, group_expr

    async def _scope_all_region_descendants(self, session: AsyncSession, roots: list[str]) -> list[str]:
        result = await session.execute(text("""
            WITH RECURSIVE tree AS (
                SELECT region_code AS code FROM power_analysis.dim_region WHERE region_code = ANY(:roots) AND active
                UNION ALL
                SELECT child.region_code FROM power_analysis.dim_region child JOIN tree parent ON child.parent_region_code=parent.code WHERE child.active
            ) SELECT code FROM tree
        """), {"roots": roots})
        return list(result.scalars())

    async def cross(self, session: AsyncSession, metric: str, periods: PeriodSet, region_code: str | None, industry_code: str | None) -> dict[str, Any]:
        regions, region_filter_codes, region_group_expr, industry_filter_codes, industries, group_expr = await self._cross_codes(session, region_code, industry_code)
        # Cross定位按已经确定的展示节点过滤，避免父级和子级事实同时进入同一张表。
        industry_filter_codes = industries
        table = "fact_daily_energy" if metric == "energy" else "fact_load_15m"
        aggregate = "SUM(value)" if metric == "energy" else "MAX(value)"
        current_params: dict[str, Any] = {"start_date": periods.current.start, "end_date": periods.current.end, "period_days": (periods.current.end - periods.current.start).days + 1, "regions": region_filter_codes, "industries": industry_filter_codes}
        compare_params: dict[str, Any] = {"start_date": periods.compare.start, "end_date": periods.compare.end, "period_days": (periods.compare.end - periods.compare.start).days + 1, "regions": region_filter_codes, "industries": industry_filter_codes}
        group_sql = "f.industry_code" if group_expr == "industry_code" else "di.major_code"
        cross_filters = ["f.stat_date BETWEEN :start_date AND :end_date", "f.region_code = ANY(:regions)", "f.industry_code = ANY(:industries)"]
        if metric == "load" and periods.hour is not None:
            cross_filters.append("EXTRACT(HOUR FROM f.time_point) = :hour")
            current_params["hour"] = periods.hour
            compare_params["hour"] = periods.hour
        base_where = " AND ".join(cross_filters)
        if metric == "load":
            sql = f"""
                SELECT region_code, industry_code, SUM(daily_value) / :period_days AS value
                FROM (
                    SELECT region_code, industry_code, stat_date, MAX(value) AS daily_value
                    FROM (
                        SELECT {region_group_expr} AS region_code, {group_sql} AS industry_code,
                               f.stat_date, f.time_point, SUM(f.value) AS value
                        FROM power_analysis.{table} f
                        JOIN power_analysis.dim_industry di ON di.industry_code=f.industry_code
                        JOIN power_analysis.dim_region dr ON dr.region_code=f.region_code
                        WHERE {base_where}
                        GROUP BY {region_group_expr}, {group_sql}, f.stat_date, f.time_point
                    ) grouped_by_point
                    GROUP BY region_code, industry_code, stat_date
                ) grouped_by_day
                GROUP BY region_code, industry_code
            """
        else:
            sql = f"SELECT {region_group_expr} AS region_code, {group_sql} AS industry_code, {aggregate.replace('value', 'f.value')} AS value FROM power_analysis.{table} f JOIN power_analysis.dim_industry di ON di.industry_code=f.industry_code JOIN power_analysis.dim_region dr ON dr.region_code=f.region_code WHERE {base_where} GROUP BY {region_group_expr}, {group_sql}"
        current_result = await session.execute(text(sql), current_params)
        compare_result = await session.execute(text(sql), compare_params)
        current = {(row["region_code"], row["industry_code"]): row["value"] or Decimal(0) for row in current_result.mappings().all()}
        compare = {(row["region_code"], row["industry_code"]): row["value"] or Decimal(0) for row in compare_result.mappings().all()}
        total_compare = sum(compare.values(), Decimal(0))
        denominator = total_compare
        region_totals = {code: sum((current.get((code, ind), Decimal(0)) - compare.get((code, ind), Decimal(0)) for ind in industries), Decimal(0)) for code in regions}
        industry_totals = {code: sum((current.get((region, code), Decimal(0)) - compare.get((region, code), Decimal(0)) for region in regions), Decimal(0)) for code in industries}
        top_regions = sorted(regions, key=lambda code: abs(region_totals[code]), reverse=True)[:10]
        top_industries = sorted(industries, key=lambda code: abs(industry_totals[code]), reverse=True)[:10]
        region_labels = await session.execute(text("SELECT region_code AS code, region_name AS name FROM power_analysis.dim_region WHERE region_code = ANY(:codes)"), {"codes": top_regions or [""]})
        if group_expr == "major_code":
            industry_labels = await session.execute(text("SELECT industry_code AS code, industry_name AS name FROM power_analysis.dim_industry WHERE industry_code = ANY(:codes)"), {"codes": top_industries or [""]})
        else:
            industry_labels = await session.execute(text("SELECT industry_code AS code, industry_name AS name FROM power_analysis.dim_industry WHERE industry_code = ANY(:codes)"), {"codes": top_industries or [""]})
        region_names = {row["code"]: row["name"] for row in region_labels.mappings().all()}
        industry_names = {row["code"]: row["name"] for row in industry_labels.mappings().all()}
        columns = [{"code": code, "name": industry_names.get(code, code), "value": float(industry_totals[code] / denominator * 100) if denominator else 0.0} for code in top_industries]
        rows = []
        for region in top_regions:
            cells = [{"code": code, "name": industry_names.get(code, code), "value": float((current.get((region, code), Decimal(0)) - compare.get((region, code), Decimal(0))) / denominator * 100) if denominator else 0.0} for code in top_industries]
            rows.append({"code": region, "name": region_names.get(region, region), "cells": cells})
        notices = [] if rows else ["当前筛选条件没有交叉定位数据"]
        if not denominator:
            notices.append("对比期总量为 0，交叉贡献无法计算")
        return {"metric_type": metric, "period": {"granularity": periods.granularity, "hour": periods.hour, "current_start": periods.current.start, "current_end": periods.current.end, "compare_start": periods.compare.start, "compare_end": periods.compare.end, "previous_start": periods.previous.start, "previous_end": periods.previous.end, "previous_compare_start": periods.previous_compare.start, "previous_compare_end": periods.previous_compare.end}, "columns": columns, "rows": rows, "notices": notices}

    async def _aggregate(self, session: AsyncSession, metric: str, period, regions, industries, group: str, hour: int | None) -> dict[str, Decimal]:
        table = "fact_daily_energy" if metric == "energy" else "fact_load_15m"
        filters = ["stat_date BETWEEN :start_date AND :end_date"]
        params: dict[str, Any] = {
            "start_date": period.start,
            "end_date": period.end,
            "period_days": (period.end - period.start).days + 1,
        }
        if regions:
            filters.append("region_code = ANY(:regions)")
            params["regions"] = regions
        else:
            filters.append("region_code IN (SELECT region_code FROM power_analysis.dim_region WHERE active AND hierarchy_level = 1)")
        if industries:
            filters.append("industry_code = ANY(:industries)")
            params["industries"] = industries
        if metric == "load" and hour is not None:
            filters.append("EXTRACT(HOUR FROM time_point) = :hour")
            params["hour"] = hour
        if metric == "load":
            result = await session.execute(text(f"""
                SELECT code, SUM(daily_value) / :period_days AS value
                FROM (
                    SELECT code, stat_date, MAX(value) AS daily_value
                    FROM (
                        SELECT {group} AS code, stat_date, time_point, SUM(value) AS value
                        FROM power_analysis.{table}
                        WHERE {' AND '.join(filters)}
                        GROUP BY {group}, stat_date, time_point
                    ) grouped_by_point
                    GROUP BY code, stat_date
                ) grouped_by_day
                GROUP BY code
            """), params)
        else:
            result = await session.execute(text(f"SELECT {group} AS code, SUM(value) AS value FROM power_analysis.{table} WHERE {' AND '.join(filters)} GROUP BY {group}"), params)
        return {row["code"]: row["value"] or Decimal(0) for row in result.mappings().all()}

    async def analyze(self, session: AsyncSession, metric: str, dimension: str, periods: PeriodSet, region_code: str | None, industry_code: str | None) -> dict[str, Any]:
        regions = await self._scope(session, "dim_region", region_code, "region_code")
        total_regions = regions
        industries = await self._scope(session, "dim_industry", industry_code, "industry_code")
        if region_code:
            if dimension == "region":
                children = await session.execute(text("SELECT region_code FROM power_analysis.dim_region WHERE active AND parent_region_code=:code ORDER BY sort_order, region_code"), {"code": region_code})
                regions = list(children.scalars()) or [region_code]
                available_total = await self._available_fact_codes(session, metric, periods, total_regions or [], "region_code")
                total_regions = [region_code] if region_code in available_total else regions
            else:
                available = await self._available_fact_codes(session, metric, periods, regions or [], "region_code")
                regions = [region_code] if region_code in available else available
        total_industries = industries
        if industry_code:
            level = await session.execute(text("SELECT level_type FROM power_analysis.dim_industry WHERE industry_code=:code AND active"), {"code": industry_code})
            selected_level = level.scalar_one_or_none()
            if selected_level == 'sector':
                scoped = await session.execute(text("SELECT industry_code FROM power_analysis.dim_industry WHERE sector_code=:code AND active AND level_type IN ('major','detail')"), {"code": industry_code})
                industries = list(scoped.scalars())
            available = await self._available_fact_codes(session, metric, periods, industries or [], "industry_code")
            industries = [industry_code] if industry_code in available else available
            total_industries = industries
        # 默认按四个一级拆解项取数，避免数据库同时存在总量、产业和明细行时重复累计。
        if dimension == "industry" and industry_code is None:
            industries = ["IND_003", "IND_004", "IND_005", "IND_006"]
            total_industries = industries
        elif dimension == "sector" and industry_code is None:
            industries = ["IND_014", "IND_021", "IND_098", "IND_103", "IND_115", "IND_121", "IND_123", "IND_124", "IND_125", "IND_126", "IND_128"]
        elif dimension == "region" and industry_code is None:
            industries = ["IND_003", "IND_004", "IND_005", "IND_006"]
        group = "industry_code" if dimension in {"industry", "sector"} else "region_code"
        current = await self._aggregate(session, metric, periods.current, regions, industries, group, periods.hour)
        compare = await self._aggregate(session, metric, periods.compare, regions, industries, group, periods.hour)
        previous = await self._aggregate(session, metric, periods.previous, regions, industries, group, periods.hour)
        previous_compare = await self._aggregate(session, metric, periods.previous_compare, regions, industries, group, periods.hour)
        total_current = sum(current.values(), Decimal(0))
        total_compare = sum(compare.values(), Decimal(0))
        previous_current = sum(previous.values(), Decimal(0))
        previous_base = sum(previous_compare.values(), Decimal(0))
        # 地区拆解使用四个产业节点作为总体口径，避免父级和明细事实重复累计。
        # 行业拆解的总体必须由11个行业分项直接合计，保证分项贡献可完整加总到总体增速。
        if industry_code is None and dimension == "region":
            total_industries = ["IND_003", "IND_004", "IND_005", "IND_006"]
            total_group = "industry_code"
            total_values = []
            for period in (periods.current, periods.compare, periods.previous, periods.previous_compare):
                total_values.append(await self._aggregate(session, metric, period, total_regions, total_industries, total_group, periods.hour))
            total_current = sum(total_values[0].values(), Decimal(0))
            total_compare = sum(total_values[1].values(), Decimal(0))
            previous_current = sum(total_values[2].values(), Decimal(0))
            previous_base = sum(total_values[3].values(), Decimal(0))
        codes = sorted(set(current) | set(compare) | set(previous) | set(previous_compare))
        if dimension in {"industry", "sector"}:
            labels = await session.execute(text("SELECT industry_code AS code, industry_name AS name FROM power_analysis.dim_industry WHERE industry_code = ANY(:codes)"), {"codes": codes or [""]})
        else:
            labels = await session.execute(text("SELECT region_code AS code, region_name AS name FROM power_analysis.dim_region WHERE region_code = ANY(:codes)"), {"codes": codes or [""]})
        names = {row["code"]: row["name"] for row in labels.mappings().all()}
        growth, previous_growth = _rate(total_current - total_compare, total_compare), _rate(previous_current - previous_base, previous_base)
        rows = []
        for code in codes:
            value, base = current.get(code, Decimal(0)), compare.get(code, Decimal(0))
            change = value - base
            contribution = _rate(change, total_compare)
            previous_contribution = _rate(previous.get(code, Decimal(0)) - previous_compare.get(code, Decimal(0)), previous_base)
            rows.append({"code": code, "name": names.get(code, code), "current_value": value, "compare_value": base, "change_value": change, "contribution_pp": contribution, "contribution_rate": _rate(change, total_current - total_compare), "own_growth_rate": _rate(change, base), "contribution_change_pp": None if contribution is None or previous_contribution is None else contribution - previous_contribution})
        rows.sort(key=lambda item: item["contribution_pp"] if item["contribution_pp"] is not None else Decimal(0), reverse=True)
        notices = []
        if total_compare == 0:
            notices.append("对比期总量为 0，增速和拉动百分点无法计算")
        if metric == "load":
            notices.append("负荷各地区、行业分别取统计周期内最大值")
        return {"metric_type": metric, "dimension": dimension, "period": {"granularity": periods.granularity, "hour": periods.hour, "current_start": periods.current.start, "current_end": periods.current.end, "compare_start": periods.compare.start, "compare_end": periods.compare.end, "previous_start": periods.previous.start, "previous_end": periods.previous.end, "previous_compare_start": periods.previous_compare.start, "previous_compare_end": periods.previous_compare.end}, "total_current": total_current, "total_compare": total_compare, "total_change": total_current - total_compare, "growth_rate": growth, "previous_growth_rate": previous_growth, "growth_difference_pp": None if growth is None or previous_growth is None else growth - previous_growth, "rows": rows, "notices": notices}

    async def trend(
        self,
        session: AsyncSession,
        metric: str,
        dimension: str,
        periods: list[PeriodSet],
        region_code: str | None,
        industry_code: str | None,
    ) -> dict[str, Any]:
        points = [
            await self.analyze(session, metric, dimension, period, region_code, industry_code)
            for period in periods
        ]
        notices: list[str] = []
        for point in points:
            for notice in point.get("notices", []):
                if notice not in notices:
                    notices.append(notice)
        return {"metric_type": metric, "dimension": dimension, "points": points, "notices": notices}

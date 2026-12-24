from datetime import date
from typing import Literal

from fastapi import APIRouter, Depends, HTTPException, Query
from pydantic import BaseModel, Field
from sqlalchemy.ext.asyncio import AsyncSession

from app.db.session import get_db
from app.modules.analysis.schemas import AnalysisResponse as ServiceAnalysisResponse
from app.modules.analysis.schemas import CrossResponse, OverviewResponse, TrendResponse
from app.modules.analysis.service import AnalysisService
from app.modules.common.periods import apply_compare_mode, build_periods

router = APIRouter(prefix="/analysis", tags=["analysis"])
service = AnalysisService()


class AnalysisRequest(BaseModel):
    metric: Literal["energy", "load"] = "energy"
    province: str = "national"
    city: str = "all"
    scope: str = "all"
    grain: Literal["day", "range", "week", "dekad", "month", "quarter", "year"] = "range"
    compare_mode: Literal["yoy", "mom", "custom"] = "yoy"
    period: str = Field(default="2025-10-17")
    range_end: str = Field(default="2025-10-31")
    dimension: Literal["industry", "sector", "region"] = "industry"


class ContributionItem(BaseModel):
    name: str
    value: float
    delta: float


class DemoAnalysisResponse(BaseModel):
    source: Literal["demo"] = "demo"
    request: AnalysisRequest
    total: dict[str, float | str]
    items: list[ContributionItem]


INDUSTRIES = [
    ContributionItem(name="第一产业", value=0.21, delta=0.21),
    ContributionItem(name="第二产业", value=3.24, delta=3.24),
    ContributionItem(name="第三产业", value=1.44, delta=1.44),
    ContributionItem(name="城乡居民生活用电", value=0.21, delta=0.21),
]
SECTORS = [
    ContributionItem(name="工业", value=3.24, delta=3.24),
    ContributionItem(name="信息传输、软件和信息技术服务业", value=1.10, delta=1.10),
    ContributionItem(name="交通运输、仓储和邮政业", value=0.52, delta=0.52),
    ContributionItem(name="批发和零售业", value=0.35, delta=0.35),
    ContributionItem(name="城乡居民生活用电", value=0.21, delta=0.21),
]
REGIONS = [
    ContributionItem(name="江苏", value=2.14, delta=2.14),
    ContributionItem(name="浙江", value=1.82, delta=1.82),
    ContributionItem(name="山东", value=1.23, delta=1.23),
    ContributionItem(name="安徽", value=0.74, delta=0.74),
]


@router.post("/preview", response_model=DemoAnalysisResponse)
async def preview(request: AnalysisRequest) -> DemoAnalysisResponse:
    items = {"industry": INDUSTRIES, "sector": SECTORS, "region": REGIONS}[request.dimension]
    return DemoAnalysisResponse(
        request=request,
        total={"current": 4390.43, "base": 4185.10, "delta": 205.33, "growth": 4.89},
        items=items,
    )


@router.get("", response_model=ServiceAnalysisResponse)
async def analysis(
    metric: str = Query("energy", pattern="^(energy|load)$"),
    dimension: str = Query("industry", pattern="^(industry|sector|region)$"),
    granularity: str = Query("month", pattern="^(year|half_year|quarter|month|dekad|week|day|hour|range)$"),
    anchor: date = Query(...),  # noqa: B008  # noqa: B008
    range_end: date | None = None,
    compare_mode: str = Query("yoy", pattern="^(yoy|mom|custom)$"),
    compare_anchor: date | None = None,
    compare_range_end: date | None = None,
    hour: int | None = Query(None, ge=0, le=23),
    region_code: str | None = None,
    industry_code: str | None = None,
    session: AsyncSession = Depends(get_db),  # noqa: B008
) -> ServiceAnalysisResponse:
    try:
        periods = apply_compare_mode(
            build_periods(granularity, anchor, hour=hour, range_end=range_end),
            compare_mode,
            compare_anchor,
            compare_range_end,
        )
        return await service.analyze(session, metric, dimension, periods, region_code, industry_code)
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@router.get("/cross", response_model=CrossResponse)
async def cross_analysis(
    metric: str = Query("energy", pattern="^(energy|load)$"),
    granularity: str = Query("month", pattern="^(year|half_year|quarter|month|dekad|week|day|hour|range)$"),
    anchor: date = Query(...),  # noqa: B008
    range_end: date | None = None,
    compare_mode: str = Query("yoy", pattern="^(yoy|mom|custom)$"),
    compare_anchor: date | None = None,
    compare_range_end: date | None = None,
    hour: int | None = Query(None, ge=0, le=23),
    region_code: str | None = None,
    industry_code: str | None = None,
    session: AsyncSession = Depends(get_db),  # noqa: B008
) -> CrossResponse:
    try:
        periods = apply_compare_mode(
            build_periods(granularity, anchor, hour=hour, range_end=range_end),
            compare_mode,
            compare_anchor,
            compare_range_end,
        )
        return await service.cross(session, metric, periods, region_code, industry_code)
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@router.get("/overview", response_model=OverviewResponse)
async def overview_analysis(
    metric: str = Query("energy", pattern="^(energy|load)$"),
    granularity: str = Query("month", pattern="^(year|half_year|quarter|month|dekad|week|day|hour|range)$"),
    anchor: date = Query(...),  # noqa: B008
    range_end: date | None = None,
    compare_mode: str = Query("yoy", pattern="^(yoy|mom|custom)$"),
    compare_anchor: date | None = None,
    compare_range_end: date | None = None,
    hour: int | None = Query(None, ge=0, le=23),
    region_code: str | None = None,
    industry_code: str | None = None,
    session: AsyncSession = Depends(get_db),  # noqa: B008
) -> OverviewResponse:
    try:
        periods = apply_compare_mode(
            build_periods(granularity, anchor, hour=hour, range_end=range_end),
            compare_mode,
            compare_anchor,
            compare_range_end,
        )
        results = {
            dimension: await service.analyze(session, metric, dimension, periods, region_code, industry_code)
            for dimension in ("industry", "sector", "region")
        }
        return {
            "metric_type": metric,
            "period": results["industry"]["period"],
            "industry": results["industry"],
            "sector": results["sector"],
            "region": results["region"],
            "notices": list(dict.fromkeys(notice for result in results.values() for notice in result["notices"])),
        }
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@router.get("/trend", response_model=TrendResponse)
async def trend_analysis(
    metric: str = Query("energy", pattern="^(energy|load)$"),
    dimension: str = Query("industry", pattern="^(industry|sector|region)$"),
    granularity: str = Query("month", pattern="^(year|half_year|quarter|month|dekad|week|day|hour|range)$"),
    anchor: list[date] = Query(..., min_length=1, max_length=24),  # noqa: B008
    range_end: list[date] | None = Query(None),  # noqa: B008
    compare_mode: str = Query("yoy", pattern="^(yoy|mom|custom)$"),
    compare_anchor: date | None = None,
    compare_range_end: date | None = None,
    hour: int | None = Query(None, ge=0, le=23),
    region_code: str | None = None,
    industry_code: str | None = None,
    session: AsyncSession = Depends(get_db),  # noqa: B008
) -> TrendResponse:
    try:
        if range_end is not None and len(range_end) not in {0, len(anchor)}:
            raise ValueError("走势周期的结束日期数量必须与起始日期一致")
        reference_anchor = anchor[-1]
        periods = [
            apply_compare_mode(
                build_periods(
                    granularity,
                    current_anchor,
                    hour=hour,
                    range_end=(range_end[index] if range_end else None),
                ),
                compare_mode,
                (
                    compare_anchor + (current_anchor - reference_anchor)
                    if compare_mode == "custom" and compare_anchor is not None
                    else compare_anchor
                ),
                (
                    compare_range_end + (current_anchor - reference_anchor)
                    if compare_mode == "custom" and compare_range_end is not None
                    else compare_range_end
                ),
            )
            for index, current_anchor in enumerate(anchor)
        ]
        return await service.trend(session, metric, dimension, periods, region_code, industry_code)
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc

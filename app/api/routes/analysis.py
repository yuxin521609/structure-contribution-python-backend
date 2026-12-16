from typing import Literal

from fastapi import APIRouter
from pydantic import BaseModel, Field

router = APIRouter(prefix="/analysis", tags=["analysis"])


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


class AnalysisResponse(BaseModel):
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


@router.post("/preview", response_model=AnalysisResponse)
async def preview(request: AnalysisRequest) -> AnalysisResponse:
    items = {"industry": INDUSTRIES, "sector": SECTORS, "region": REGIONS}[request.dimension]
    return AnalysisResponse(
        request=request,
        total={"current": 4390.43, "base": 4185.10, "delta": 205.33, "growth": 4.89},
        items=items,
    )

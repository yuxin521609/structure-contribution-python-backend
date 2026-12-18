from datetime import date
from typing import Literal

from pydantic import BaseModel, Field


class PeriodResponse(BaseModel):
    granularity: Literal["year", "half_year", "quarter", "month", "dekad", "week", "day", "hour", "range"]
    hour: int | None
    current_start: date
    current_end: date
    compare_start: date
    compare_end: date
    previous_start: date
    previous_end: date
    previous_compare_start: date
    previous_compare_end: date


class AnalysisRow(BaseModel):
    code: str
    name: str
    current_value: float
    compare_value: float
    change_value: float
    contribution_pp: float | None
    contribution_rate: float | None
    own_growth_rate: float | None
    contribution_change_pp: float | None


class AnalysisResponse(BaseModel):
    metric_type: Literal["energy", "load"]
    dimension: Literal["industry", "sector", "region"]
    period: PeriodResponse
    total_current: float
    total_compare: float
    total_change: float
    growth_rate: float | None
    previous_growth_rate: float | None
    growth_difference_pp: float | None
    rows: list[AnalysisRow]
    notices: list[str] = Field(default_factory=list)


class TrendResponse(BaseModel):
    metric_type: Literal["energy", "load"]
    dimension: Literal["industry", "sector", "region"]
    points: list[AnalysisResponse]
    notices: list[str] = Field(default_factory=list)


class OverviewResponse(BaseModel):
    metric_type: Literal["energy", "load"]
    period: PeriodResponse
    industry: AnalysisResponse
    sector: AnalysisResponse
    region: AnalysisResponse
    notices: list[str] = Field(default_factory=list)


class CrossCell(BaseModel):
    code: str
    name: str
    value: float


class CrossRow(BaseModel):
    code: str
    name: str
    cells: list[CrossCell]


class CrossResponse(BaseModel):
    metric_type: Literal["energy", "load"]
    period: PeriodResponse
    columns: list[CrossCell]
    rows: list[CrossRow]
    notices: list[str] = Field(default_factory=list)

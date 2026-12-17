import calendar
from dataclasses import dataclass
from datetime import date, timedelta

GRANULARITIES = {"year", "half_year", "quarter", "month", "week", "day", "hour", "range"}


@dataclass(frozen=True)
class Period:
    start: date
    end: date


@dataclass(frozen=True)
class PeriodSet:
    granularity: str
    current: Period
    compare: Period
    previous: Period
    previous_compare: Period
    hour: int | None = None


def _last_day(year: int, month: int) -> int:
    return calendar.monthrange(year, month)[1]


def _shift_year(period: Period, years: int) -> Period:
    year = period.end.year + years
    return Period(
        period.start.replace(year=period.start.year + years),
        period.end.replace(year=year, day=min(period.end.day, _last_day(year, period.end.month))),
    )


def _period(granularity: str, anchor: date, end: date | None = None) -> Period:
    if granularity == "range":
        return Period(anchor, end or anchor)
    if granularity == "year":
        return Period(date(anchor.year, 1, 1), date(anchor.year, 12, 31))
    if granularity == "half_year":
        month = 1 if anchor.month <= 6 else 7
        return Period(date(anchor.year, month, 1), date(anchor.year, month + 5, _last_day(anchor.year, month + 5)))
    if granularity == "quarter":
        month = ((anchor.month - 1) // 3) * 3 + 1
        return Period(date(anchor.year, month, 1), date(anchor.year, month + 2, _last_day(anchor.year, month + 2)))
    if granularity == "month":
        return Period(date(anchor.year, anchor.month, 1), date(anchor.year, anchor.month, _last_day(anchor.year, anchor.month)))
    if granularity == "week":
        start = anchor - timedelta(days=anchor.weekday())
        return Period(start, start + timedelta(days=6))
    if granularity in {"day", "hour"}:
        return Period(anchor, anchor)
    raise ValueError("不支持的统计粒度")


def build_periods(granularity: str, anchor: date, as_of: date | None = None, hour: int | None = None, range_end: date | None = None) -> PeriodSet:
    if granularity not in GRANULARITIES:
        raise ValueError("不支持的统计粒度")
    as_of = as_of or (date.today() - timedelta(days=1))
    if anchor > as_of:
        raise ValueError("分析日期不能晚于当前日期前一天")
    if granularity == "range" and (range_end is None or range_end < anchor):
        raise ValueError("多日粒度必须提供不早于起始日的结束日期")
    current_raw = _period(granularity, anchor, range_end)
    current = Period(current_raw.start, min(current_raw.end, as_of))
    if current.end < current.start:
        raise ValueError("统计周期没有可分析数据")
    if granularity == "hour" and hour is None:
        raise ValueError("小时粒度必须提供 hour")
    if granularity == "range":
        previous_end = current.start - timedelta(days=1)
        previous = Period(previous_end - (current.end - current.start), previous_end)
    else:
        previous_raw = _period(granularity, current.start - timedelta(days=1))
        previous = Period(previous_raw.start, min(previous_raw.end, as_of))
    return PeriodSet(granularity, current, _shift_year(current, -1), previous, _shift_year(previous, -1), hour)

import calendar
from dataclasses import dataclass
from datetime import date, timedelta

from app.core.time import business_today

GRANULARITIES = {"year", "half_year", "quarter", "month", "dekad", "week", "day", "hour", "range"}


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
    def shift(value: date) -> date:
        year = value.year + years
        return value.replace(year=year, day=min(value.day, _last_day(year, value.month)))

    # Shift both boundaries independently. Adding the original number of days
    # to the shifted start turns 2024-02-29 into 2023-03-01 and makes a leap
    # year contain an extra day in the comparison period.
    return Period(shift(period.start), shift(period.end))


def _previous_equal_period(granularity: str, period: Period) -> Period:
    """Return the immediately preceding period with the same observed length.

    This matters for an incomplete current month/week (for example Dec 1-15):
    month-on-month must compare it with Nov 1-15 instead of the whole month.
    """
    length = period.end - period.start
    if granularity == "range":
        previous_end = period.start - timedelta(days=1)
        return Period(previous_end - length, previous_end)
    previous_raw = _period(granularity, period.start - timedelta(days=1))
    current_raw = _period(granularity, period.start)
    if period.end == current_raw.end:
        return previous_raw
    return Period(previous_raw.start, min(previous_raw.end, previous_raw.start + length))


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
    if granularity == "dekad":
        start_day = 1 if anchor.day <= 10 else 11 if anchor.day <= 20 else 21
        end_day = 10 if start_day == 1 else 20 if start_day == 11 else _last_day(anchor.year, anchor.month)
        return Period(date(anchor.year, anchor.month, start_day), date(anchor.year, anchor.month, end_day))
    if granularity == "week":
        start = anchor - timedelta(days=anchor.weekday())
        return Period(start, start + timedelta(days=6))
    if granularity in {"day", "hour"}:
        return Period(anchor, anchor)
    raise ValueError("不支持的统计粒度")


def build_periods(granularity: str, anchor: date, as_of: date | None = None, hour: int | None = None, range_end: date | None = None) -> PeriodSet:
    if granularity not in GRANULARITIES:
        raise ValueError("不支持的统计粒度")
    as_of = as_of or (business_today() - timedelta(days=1))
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
        previous = previous_raw
    return PeriodSet(granularity, current, _shift_year(current, -1), previous, _shift_year(previous, -1), hour)


def apply_compare_mode(
    periods: PeriodSet,
    compare_mode: str = "yoy",
    compare_anchor: date | None = None,
    compare_range_end: date | None = None,
    as_of: date | None = None,
) -> PeriodSet:
    """Apply the selected comparison rule to an already validated period set.

    ``yoy`` keeps the calendar-year comparison. ``mom`` compares the current
    period with the immediately preceding equal-length period. ``custom`` uses
    the supplied anchor and the same granularity/length as the current period.
    """
    if compare_mode == "yoy":
        if periods.granularity == "week":
            compare = Period(periods.current.start - timedelta(days=364), periods.current.end - timedelta(days=364))
            previous_compare = Period(periods.previous.start - timedelta(days=364), periods.previous.end - timedelta(days=364))
            return PeriodSet(periods.granularity, periods.current, compare, periods.previous, previous_compare, periods.hour)
        return periods
    if compare_mode not in {"mom", "custom"}:
        raise ValueError("不支持的对比方式")

    if compare_mode == "mom":
        compare = _previous_equal_period(periods.granularity, periods.current)
    else:
        if compare_anchor is None:
            raise ValueError("自定义对比必须提供对比日期")
        if periods.granularity == "range":
            length = periods.current.end - periods.current.start
            compare_end = compare_range_end or (compare_anchor + length)
            if compare_end < compare_anchor:
                raise ValueError("自定义对比结束日期不能早于开始日期")
            compare = Period(compare_anchor, compare_end)
        else:
            compare_raw = _period(periods.granularity, compare_anchor)
            observed_length = periods.current.end - periods.current.start
            compare = Period(
                compare_raw.start,
                min(compare_raw.end, compare_raw.start + observed_length),
            )

    if compare.end >= periods.current.start:
        raise ValueError("对比周期必须早于统计周期")

    as_of = as_of or (business_today() - timedelta(days=1))
    if compare.start > as_of:
        raise ValueError("对比日期不能晚于当前日期前一天")
    compare = Period(compare.start, min(compare.end, as_of))
    if compare.end < compare.start:
        raise ValueError("对比周期没有可分析数据")

    previous = _previous_equal_period(periods.granularity, periods.current)
    if compare_mode == "mom":
        previous_compare = _previous_equal_period(periods.granularity, compare)
    else:
        previous_compare = _previous_equal_period(periods.granularity, compare)
    return PeriodSet(periods.granularity, periods.current, compare, previous, previous_compare, periods.hour)

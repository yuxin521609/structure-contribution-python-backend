from datetime import date

from fastapi import APIRouter, HTTPException, Query

from app.modules.common.periods import build_periods

router = APIRouter(prefix="/periods", tags=["analysis"])


@router.get("")
async def get_periods(granularity: str, anchor: date, range_end: date | None = None, hour: int | None = Query(None, ge=0, le=23)) -> dict:
    try:
        periods = build_periods(granularity, anchor, hour=hour, range_end=range_end)
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc
    return {"granularity": periods.granularity, "hour": periods.hour, "current_start": periods.current.start, "current_end": periods.current.end, "compare_start": periods.compare.start, "compare_end": periods.compare.end, "previous_start": periods.previous.start, "previous_end": periods.previous.end, "previous_compare_start": periods.previous_compare.start, "previous_compare_end": periods.previous_compare.end}

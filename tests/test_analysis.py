from datetime import date

from fastapi.testclient import TestClient

from app.main import app
from app.modules.common.periods import apply_compare_mode, build_periods

client = TestClient(app)


def test_analysis_preview() -> None:
    response = client.post("/api/analysis/preview", json={"dimension": "industry"})
    assert response.status_code == 200
    payload = response.json()
    assert payload["source"] == "demo"
    assert payload["total"]["growth"] == 4.89
    assert len(payload["items"]) == 4


def test_compare_modes_use_different_periods() -> None:
    periods = build_periods("month", date(2026, 12, 1), as_of=date(2026, 12, 15))
    yoy = apply_compare_mode(periods, "yoy", as_of=date(2026, 12, 15))
    mom = apply_compare_mode(periods, "mom", as_of=date(2026, 12, 15))

    assert (yoy.current.start, yoy.current.end) == (date(2026, 12, 1), date(2026, 12, 15))
    assert (yoy.compare.start, yoy.compare.end) == (date(2025, 12, 1), date(2025, 12, 15))
    assert (mom.compare.start, mom.compare.end) == (date(2026, 11, 1), date(2026, 11, 15))
    assert (mom.previous_compare.start, mom.previous_compare.end) == (date(2026, 10, 1), date(2026, 10, 15))


def test_period_boundaries_match_business_rules() -> None:
    as_of = date(2026, 12, 17)
    week = apply_compare_mode(build_periods("week", date(2026, 10, 19), as_of=as_of), "yoy", as_of=as_of)
    assert (week.compare.start, week.compare.end) == (date(2025, 10, 20), date(2025, 10, 26))

    month = apply_compare_mode(build_periods("month", date(2026, 2, 1), as_of=as_of), "mom", as_of=as_of)
    assert (month.compare.start, month.compare.end) == (date(2026, 1, 1), date(2026, 1, 31))

    dekad = apply_compare_mode(build_periods("dekad", date(2026, 10, 1), as_of=as_of), "yoy", as_of=as_of)
    assert (dekad.current.start, dekad.current.end) == (date(2026, 10, 1), date(2026, 10, 10))

    leap_day = apply_compare_mode(build_periods("day", date(2024, 2, 29), as_of=as_of), "yoy", as_of=as_of)
    assert (leap_day.compare.start, leap_day.compare.end) == (date(2023, 2, 28), date(2023, 2, 28))

    custom = apply_compare_mode(build_periods("month", date(2026, 10, 1), as_of=as_of), "custom", date(2026, 7, 1), as_of=as_of)
    assert (custom.previous.start, custom.previous.end) == (date(2026, 9, 1), date(2026, 9, 30))
    assert (custom.previous_compare.start, custom.previous_compare.end) == (date(2026, 6, 1), date(2026, 6, 30))

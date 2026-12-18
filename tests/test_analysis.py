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

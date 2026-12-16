from fastapi.testclient import TestClient

from app.main import app

client = TestClient(app)


def test_analysis_preview() -> None:
    response = client.post("/api/analysis/preview", json={"dimension": "industry"})
    assert response.status_code == 200
    payload = response.json()
    assert payload["source"] == "demo"
    assert payload["total"]["growth"] == 4.89
    assert len(payload["items"]) == 4

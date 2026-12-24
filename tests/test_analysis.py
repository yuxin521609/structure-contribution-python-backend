from datetime import date

from fastapi.testclient import TestClient

from app.main import app
from app.modules.common.periods import apply_compare_mode, build_periods
from app.modules.dataset.service import read_rows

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


def test_yoy_keeps_calendar_boundaries_across_leap_years() -> None:
    leap_month = apply_compare_mode(
        build_periods("month", date(2024, 2, 1), as_of=date(2024, 12, 31)),
        "yoy",
        as_of=date(2024, 12, 31),
    )
    assert (leap_month.compare.start, leap_month.compare.end) == (
        date(2023, 2, 1),
        date(2023, 2, 28),
    )

    leap_year = apply_compare_mode(
        build_periods("year", date(2024, 1, 1), as_of=date(2024, 12, 31)),
        "yoy",
        as_of=date(2024, 12, 31),
    )
    assert (leap_year.compare.start, leap_year.compare.end) == (
        date(2023, 1, 1),
        date(2023, 12, 31),
    )


def test_custom_compare_keeps_incomplete_period_length() -> None:
    periods = build_periods("month", date(2026, 12, 1), as_of=date(2026, 12, 23))
    custom = apply_compare_mode(
        periods,
        "custom",
        compare_anchor=date(2026, 7, 1),
        as_of=date(2026, 12, 23),
    )
    assert (custom.compare.start, custom.compare.end) == (
        date(2026, 7, 1),
        date(2026, 7, 23),
    )


def test_chinese_import_headers_map_to_backend_fields() -> None:
    content = "指标类型,统计日期,地区编码,行业编码,时间点,数值,单位,备注\nenergy,2025-12-01,110000,IND_021,,1234.56,kWh,示例\n".encode("utf-8-sig")
    rows = read_rows("模板.csv", content)
    assert rows[0]["metric_type"] == "energy"
    assert rows[0]["region_code"] == "110000"
    assert rows[0]["unit"] == "kWh"


def test_import_values_reject_non_finite_numbers() -> None:
    from app.modules.dataset.service import _value

    for raw in ("NaN", "Infinity", "-Infinity"):
        try:
            _value(raw)
        except ValueError:
            continue
        raise AssertionError(f"{raw} must be rejected")


def test_import_dictionary_labels_resolve_to_codes() -> None:
    from app.modules.dataset.service import _resolve_dictionary_value

    regions = [
        {"region_code": "NATIONAL", "region_name": "国网经营区", "region_type": "nation", "parent_region_code": None},
        {"region_code": "110000", "region_name": "北京", "region_type": "province", "parent_region_code": "NATIONAL"},
        {"region_code": "BIZ-CITY-1", "region_name": "朝阳", "region_type": "city", "parent_region_code": "110000"},
    ]
    industries = [
        {"industry_code": "IND_004", "industry_name": "第二产业", "parent_code": None, "selectable": True},
        {"industry_code": "IND_021", "industry_name": "工业", "parent_code": "IND_004", "selectable": True},
    ]
    assert _resolve_dictionary_value("北京 / 朝阳", regions, "region_code", "region_name", "parent_region_code", "地区") == "BIZ-CITY-1"
    assert _resolve_dictionary_value("第二产业 / 工业", industries, "industry_code", "industry_name", "parent_code", "行业", True) == "IND_021"


def test_xlsx_import_reads_the_blank_import_sheet() -> None:
    from io import BytesIO

    from openpyxl import Workbook

    workbook = Workbook()
    example = workbook.active
    example.title = "填写示例"
    example.append(["指标类型", "统计日期", "地区编码", "行业编码", "时间点", "数值", "单位", "备注"])
    example.append(["load", "2025-12-01", "110000", "IND_021", "00:00", 29120, "MW", "示例"])
    target = workbook.create_sheet("导入数据")
    target.append(["指标类型", "统计日期", "地区编码", "行业编码", "时间点", "数值", "单位", "备注"])
    target.append(["energy", "2025-12-01", "110000", "IND_021", None, 1234.56, "kWh", "实际数据"])
    stream = BytesIO()
    workbook.save(stream)
    rows = read_rows("模板.xlsx", stream.getvalue())
    assert len(rows) == 1
    assert rows[0]["metric_type"] == "energy"

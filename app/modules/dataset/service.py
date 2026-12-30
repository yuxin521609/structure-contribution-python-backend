import csv
import hashlib
import io
import re
from datetime import date, datetime, timedelta
from decimal import Decimal, InvalidOperation
from typing import Any
from zipfile import BadZipFile

from openpyxl import load_workbook
from openpyxl.utils.exceptions import InvalidFileException
from sqlalchemy import text
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.config import settings
from app.core.time import business_today

HEADERS = ["metric_type", "stat_date", "frequency", "region_code", "industry_code", "time_point", "value", "unit", "remark"]
LEGACY_HEADERS = ["metric_type", "stat_date", "region_code", "industry_code", "time_point", "value", "unit", "remark"]
HEADER_ALIASES = {
    "指标类型": "metric_type", "指标": "metric_type", "metric_type": "metric_type",
    "统计日期": "stat_date", "stat_date": "stat_date", "\u6570\u636e\u9891\u7387": "frequency", "\u9891\u7387": "frequency", "frequency": "frequency", "data_frequency": "frequency",
    "地区": "region_code", "地区名称": "region_code", "地区路径": "region_code",
    "地区编码": "region_code", "region_code": "region_code",
    "行业": "industry_code", "行业或产业": "industry_code", "行业名称": "industry_code", "行业路径": "industry_code",
    "行业编码": "industry_code", "industry_code": "industry_code",
    "时间点": "time_point", "time_point": "time_point",
    "数值": "value", "value": "value",
    "单位": "unit", "unit": "unit",
    "备注": "remark", "remark": "remark",
}
UNIT_ALIASES = {
    "千瓦时": "kWh", "千瓦时（kWh）": "kWh", "千瓦时(kWh)": "kWh", "kWh": "kWh",
    "千瓦": "kW", "兆瓦": "MW", "兆瓦（MW）": "MW", "兆瓦(MW)": "MW", "MW": "MW",
    "万千瓦": "万kW",
}
METRIC_ALIASES = {
    "energy": "energy", "用电量": "energy", "电量": "energy",
    "load": "load", "用电负荷": "load", "负荷": "load",
}
FREQUENCY_ALIASES = {
    "": "daily", "daily": "daily", "day": "daily", "\u65e5": "daily", "\u65e5\u6570\u636e": "daily",
    "monthly": "monthly", "month": "monthly", "\u6708": "monthly", "\u6708\u6570\u636e": "monthly",
    "15m": "15m", "15min": "15m", "\u0031\u0035\u5206\u949f": "15m", "quarter_hour": "15m",
}


def _label_key(value: Any) -> str:
    normalized = "".join(str(value or "").strip().lower().split())
    normalized = re.sub(r"^(?:十一|十二|一|二|三|四|五|六|七|八|九|十)[、.．]", "", normalized)
    normalized = re.sub(r"^b[、.．]", "", normalized)
    normalized = normalized.replace("城乡居民生活用电合计", "城乡居民生活用电")
    return normalized.replace("／", "/").replace(">", "/")


def _dictionary_path(code: str, rows_by_code: dict[str, dict[str, Any]], name_key: str, parent_key: str) -> str:
    names: list[str] = []
    current = code
    seen: set[str] = set()
    while current and current not in seen:
        seen.add(current)
        row = rows_by_code.get(current)
        if not row:
            break
        if row.get("region_type") != "nation":
            names.append(str(row[name_key]))
        current = row.get(parent_key)
    return " / ".join(reversed(names))


def _resolve_dictionary_value(
    raw: Any,
    rows: list[dict[str, Any]],
    code_key: str,
    name_key: str,
    parent_key: str,
    label: str,
    selectable_only: bool = False,
) -> str:
    value = str(raw or "").strip()
    if not value:
        return ""
    rows_by_code = {str(row[code_key]): row for row in rows}
    if value in rows_by_code:
        row = rows_by_code[value]
        if selectable_only and not row.get("selectable", False):
            raise ValueError(f"{label}编码“{value}”不可导入")
        return value
    key = _label_key(value)
    path_matches = [
        str(row[code_key])
        for row in rows
        if _label_key(_dictionary_path(str(row[code_key]), rows_by_code, name_key, parent_key)) == key
        and (not selectable_only or row.get("selectable", False))
    ]
    if len(path_matches) == 1:
        return path_matches[0]
    name_matches = [
        str(row[code_key])
        for row in rows
        if _label_key(row[name_key]) == key and (not selectable_only or row.get("selectable", False))
    ]
    if len(name_matches) == 1:
        return name_matches[0]
    if len(name_matches) > 1 or len(path_matches) > 1:
        raise ValueError(f"{label}“{value}”存在多个匹配项，请填写完整路径或编码")
    raise ValueError(f"{label}“{value}”不存在、已停用或不可导入")


def _date(value: Any) -> date:
    if isinstance(value, datetime):
        return value.date()
    if isinstance(value, date):
        return value
    return date.fromisoformat(str(value).strip())


def _time(value: Any) -> str | None:
    if value in (None, ""):
        return None
    text_value = value.strftime("%H:%M") if hasattr(value, "strftime") else str(value).strip()
    if len(text_value) != 5 or text_value[2] != ":":
        raise ValueError("时间必须为 HH:MM")
    hour, minute = int(text_value[:2]), int(text_value[3:])
    if not 0 <= hour <= 23 or minute not in {0, 15, 30, 45}:
        raise ValueError("时间必须为 15 分钟间隔")
    return text_value


def _value(raw: Any) -> Decimal:
    try:
        value = Decimal(str(raw).strip())
    except (InvalidOperation, ValueError):
        raise ValueError("数值格式错误") from None
    if not value.is_finite():
        raise ValueError("数值必须是有限数字")
    if value < 0:
        raise ValueError("数值不能为负")
    if value > Decimal("999999999999999999.999999"):
        raise ValueError("\u6570\u503c\u8d85\u8fc7\u6570\u636e\u5e93\u5141\u8bb8\u8303\u56f4")
    return value


def read_rows(filename: str, content: bytes, max_rows: int = 100_000) -> list[dict[str, Any]]:
    def normalize(fieldnames: list[Any] | None) -> list[str]:
        names = [str(value or "").strip().lstrip("\ufeff") for value in (fieldnames or [])]
        mapped = [HEADER_ALIASES.get(name) for name in names]
        if mapped not in (HEADERS, LEGACY_HEADERS):
            raise ValueError("template headers are invalid, please use the downloaded template")
        return mapped

    if filename.lower().endswith(".csv"):
        reader = csv.DictReader(io.StringIO(content.decode("utf-8-sig")))
        mapped = normalize(reader.fieldnames)
        rows = []
        for row in reader:
            if len(rows) >= max_rows:
                raise ValueError(f"导入行数不能超过 {max_rows}")
            rows.append({canonical: row.get(source) for canonical, source in zip(mapped, reader.fieldnames or [])})
    elif filename.lower().endswith(".xlsx"):
        workbook = load_workbook(io.BytesIO(content), read_only=True, data_only=True)
        sheet = workbook["\u5bfc\u5165\u6570\u636e"] if "\u5bfc\u5165\u6570\u636e" in workbook.sheetnames else (workbook.worksheets[1] if len(workbook.worksheets) > 1 else workbook.active)
        rows = list(sheet.values)
        if not rows:
            raise ValueError("template has no header")
        mapped = normalize(list(rows[0]))
        normalized_rows = []
        for row in rows[1:]:
            if not any(v not in (None, "") for v in row):
                continue
            if len(normalized_rows) >= max_rows:
                raise ValueError(f"导入行数不能超过 {max_rows}")
            normalized_rows.append(dict(zip(mapped, row)))
        rows = normalized_rows
    else:
        raise ValueError("only .csv and .xlsx files are supported")
    if mapped == LEGACY_HEADERS:
        for row in rows:
            row["frequency"] = "daily"
    return rows


class DatasetService:
    async def import_file(self, session: AsyncSession, filename: str, content: bytes, operator_id: str | None = None) -> dict[str, Any]:
        digest = hashlib.sha256(content).hexdigest()
        errors: list[dict[str, Any]] = []
        try:
            rows = read_rows(filename, content, settings.max_import_rows)
        except (ValueError, BadZipFile, InvalidFileException, OSError, UnicodeDecodeError, csv.Error) as exc:
            rows, errors = [], [{"row_no": 1, "field_name": "header", "error_code": "INVALID_FILE", "message": str(exc)}]
        if not rows and not errors:
            errors.append({"row_no": 2, "field_name": "row", "error_code": "EMPTY_FILE", "message": "文件没有可导入的数据行"})
        batch_result = (await session.execute(text("""
            INSERT INTO power_analysis.import_batch(file_name,file_sha256,file_size_bytes,status,operator_id,total_rows)
            VALUES (:filename,:digest,:size,'VALIDATING',:operator,:total)
            ON CONFLICT (file_sha256) DO NOTHING
            RETURNING batch_id
        """), {"filename": filename, "digest": digest, "size": len(content), "operator": operator_id, "total": len(rows)})).scalar_one_or_none()
        if batch_result is None:
            duplicate = (await session.execute(text("SELECT batch_id FROM power_analysis.import_batch WHERE file_sha256=:digest"), {"digest": digest})).scalar_one()
            return {"batch_id": duplicate, "status": "DUPLICATE", "total_rows": 0, "inserted_rows": 0, "updated_rows": 0, "error_count": 1, "errors": [{"error_code": "DUPLICATE_FILE", "message": "文件已导入"}]}
        batch = batch_result
        regions = [
            dict(row)
            for row in (
                await session.execute(text("""
                    SELECT region_code, region_name, region_type, parent_region_code
                    FROM power_analysis.dim_region
                    WHERE active
                """))
            ).mappings().all()
        ]
        industries = [
            dict(row)
            for row in (
                await session.execute(text("""
                    SELECT industry_code, industry_name, parent_code, selectable
                    FROM power_analysis.dim_industry
                    WHERE active
                """))
            ).mappings().all()
        ]
        normalized: list[dict[str, Any]] = []
        seen: set[tuple[Any, ...]] = set()
        points: dict[tuple[Any, ...], set[str]] = {}
        as_of = business_today() - timedelta(days=1)
        for row_no, row in enumerate(rows, 2):
            try:
                metric, region_input, industry_input, unit = (
                    str(row.get(key) or "").strip()
                    for key in ("metric_type", "region_code", "industry_code", "unit")
                )
                frequency = FREQUENCY_ALIASES.get(str(row.get("frequency") or "").strip().lower(), "")
                if not frequency:
                    raise ValueError("frequency must be daily, monthly, or 15m")
                metric = METRIC_ALIASES.get(_label_key(metric), "")
                region = _resolve_dictionary_value(
                    region_input, regions, "region_code", "region_name", "parent_region_code", "\u5730\u533a"
                )
                industry = _resolve_dictionary_value(
                    industry_input, industries, "industry_code", "industry_name", "parent_code", "\u884c\u4e1a", selectable_only=True
                )
                unit = UNIT_ALIASES.get(unit, unit)
                stat_date, point = _date(row.get("stat_date")), _time(row.get("time_point"))
                if metric not in {"energy", "load"} or not region or not industry or not unit:
                    raise ValueError("\u6307\u6807\u3001\u5730\u533a\u3001\u884c\u4e1a\u548c\u5355\u4f4d\u5747\u4e3a\u5fc5\u586b")
                expected_unit = "kWh" if metric == "energy" else "MW"
                if unit != expected_unit:
                    raise ValueError(f"{metric} \u6307\u6807\u5355\u4f4d\u5fc5\u987b\u4e3a {expected_unit}")
                if metric == "energy" and frequency == "15m":
                    raise ValueError("\u7528\u7535\u91cf\u53ea\u652f\u6301\u65e5\u6216\u6708\u9891\u7387")
                if metric == "load" and frequency == "daily":
                    raise ValueError("\u8d1f\u8377\u53ea\u652f\u6301 15 \u5206\u949f\u6216\u6708\u9891\u7387")
                if metric == "load" and frequency == "15m" and point is None:
                    raise ValueError("\u8d1f\u8377\u5fc5\u987b\u586b\u5199\u65f6\u95f4\u70b9")
                if metric == "load" and frequency == "monthly" and point is not None:
                    raise ValueError("\u6708\u5ea6\u8d1f\u8377\u4e0d\u80fd\u586b\u5199\u65f6\u95f4\u70b9")
                if metric == "energy" and point is not None:
                    raise ValueError("\u7528\u7535\u91cf\u4e0d\u80fd\u586b\u5199\u65f6\u95f4\u70b9")
                value = _value(row.get("value"))
                if frequency == "monthly":
                    if stat_date.day != 1:
                        raise ValueError("\u6708\u5ea6\u6570\u636e\u7684\u7edf\u8ba1\u65e5\u671f\u5fc5\u987b\u586b\u5199\u5f53\u67081\u65e5")
                    next_month = date(stat_date.year + (1 if stat_date.month == 12 else 0), 1 if stat_date.month == 12 else stat_date.month + 1, 1)
                    month_end = next_month - timedelta(days=1)
                    if month_end > as_of:
                        raise ValueError("\u6708\u5ea6\u6570\u636e\u5b8c\u6574\u6708\u4efd\u4e0d\u5f97\u665a\u4e8e\u5f53\u524d\u65e5\u671f\u524d\u4e00\u5929")
                    expanded = [(stat_date, value)] if metric == "load" else [(stat_date + timedelta(days=index), value / month_end.day) for index in range(month_end.day)]
                else:
                    if stat_date > as_of:
                        raise ValueError("\u65e5\u671f\u4e0d\u5f97\u665a\u4e8e\u5f53\u524d\u65e5\u671f\u524d\u4e00\u5929")
                    expanded = [(stat_date, value)]
                for expanded_date, expanded_value in expanded:
                    if len(normalized) >= settings.max_import_expanded_rows:
                        errors.append({"row_no": row_no, "field_name": "frequency", "error_code": "IMPORT_ROWS_EXPANDED", "message": f"展开后的导入行数不能超过 {settings.max_import_expanded_rows}"})
                        break
                    key = (metric, expanded_date, region, industry, point, unit)
                    if key in seen:
                        raise ValueError("\u6587\u4ef6\u5185\u4e1a\u52a1\u952e\u91cd\u590d")
                    seen.add(key)
                    if metric == "load" and frequency == "15m":
                        points.setdefault((expanded_date, region, industry, unit), set()).add(point)
                    normalized.append({"metric": metric, "frequency": frequency, "date": expanded_date, "point": point, "region": region, "industry": industry, "unit": unit, "value": expanded_value, "row_no": row_no})
                if errors and errors[-1].get("error_code") == "IMPORT_ROWS_EXPANDED":
                    break
            except (ValueError, TypeError) as exc:
                errors.append({"row_no": row_no, "field_name": "row", "error_code": "INVALID_ROW", "message": str(exc)})
        for key, values in points.items():
            if len(values) != 96:
                errors.append({"row_no": None, "field_name": "time_point", "error_code": "LOAD_POINTS_INCOMPLETE", "message": f"负荷对象应有 96 个点，当前 {len(values)} 个"})
        if errors:
            await session.execute(text("UPDATE power_analysis.import_batch SET status='REJECTED',error_count=:count,error_summary=CAST(:summary AS jsonb),finished_at=now() WHERE batch_id=:batch"), {"count": len(errors), "summary": __import__("json").dumps(errors, ensure_ascii=False), "batch": batch})
            for error in errors:
                await session.execute(text("INSERT INTO power_analysis.import_batch_error(batch_id,row_no,field_name,error_code,message) VALUES (:batch,:row,:field,:code,:message)"), {"batch": batch, "row": error.get("row_no"), "field": error.get("field_name"), "code": error["error_code"], "message": error["message"]})
            return {"batch_id": batch, "status": "REJECTED", "total_rows": len(rows), "inserted_rows": 0, "updated_rows": 0, "error_count": len(errors), "errors": errors}
        inserted = updated = 0
        for item in normalized:
            if item["metric"] == "energy":
                result = await session.execute(text("""
                    INSERT INTO power_analysis.fact_daily_energy(stat_date,region_code,industry_code,value,unit,batch_id,source_row_no)
                    VALUES (:date,:region,:industry,:value,:unit,:batch,:row)
                    ON CONFLICT(stat_date,region_code,industry_code) DO UPDATE SET value=EXCLUDED.value,unit=EXCLUDED.unit,batch_id=EXCLUDED.batch_id,source_row_no=EXCLUDED.source_row_no,imported_at=now()
                    RETURNING (xmax = 0) AS inserted
                """), item | {"batch": batch})
            elif item["frequency"] == "monthly":
                result = await session.execute(text("""
                    INSERT INTO power_analysis.fact_monthly_load(stat_month,region_code,industry_code,value,unit,batch_id,source_row_no)
                    VALUES (:date,:region,:industry,:value,:unit,:batch,:row)
                    ON CONFLICT(stat_month,region_code,industry_code) DO UPDATE SET value=EXCLUDED.value,unit=EXCLUDED.unit,batch_id=EXCLUDED.batch_id,source_row_no=EXCLUDED.source_row_no,imported_at=now()
                    RETURNING (xmax = 0) AS inserted
                """), item | {"batch": batch})
            else:
                result = await session.execute(text("""
                    INSERT INTO power_analysis.fact_load_15m(stat_date,time_point,region_code,industry_code,value,unit,batch_id,source_row_no)
                    VALUES (:date,:point,:region,:industry,:value,:unit,:batch,:row)
                    ON CONFLICT(stat_date,time_point,region_code,industry_code) DO UPDATE SET value=EXCLUDED.value,unit=EXCLUDED.unit,batch_id=EXCLUDED.batch_id,source_row_no=EXCLUDED.source_row_no,imported_at=now()
                    RETURNING (xmax = 0) AS inserted
                """), item | {"batch": batch})
            if result.scalar_one():
                inserted += 1
            else:
                updated += 1
        await session.execute(text("UPDATE power_analysis.import_batch SET status='SUCCEEDED',inserted_rows=:inserted,updated_rows=:updated,finished_at=now() WHERE batch_id=:batch"), {"inserted": inserted, "updated": updated, "batch": batch})
        return {"batch_id": batch, "status": "SUCCEEDED", "total_rows": len(rows), "inserted_rows": inserted, "updated_rows": updated, "error_count": 0, "errors": []}

import csv
import hashlib
import io
from datetime import date, datetime, timedelta
from decimal import Decimal, InvalidOperation
from typing import Any

from openpyxl import load_workbook
from sqlalchemy import text
from sqlalchemy.ext.asyncio import AsyncSession

HEADERS = ["metric_type", "stat_date", "region_code", "industry_code", "time_point", "value", "unit", "remark"]
HEADER_ALIASES = {
    "指标类型": "metric_type", "metric_type": "metric_type",
    "统计日期": "stat_date", "stat_date": "stat_date",
    "地区编码": "region_code", "region_code": "region_code",
    "行业编码": "industry_code", "industry_code": "industry_code",
    "时间点": "time_point", "time_point": "time_point",
    "数值": "value", "value": "value",
    "单位": "unit", "unit": "unit",
    "备注": "remark", "remark": "remark",
}
UNIT_ALIASES = {"千瓦时": "kWh", "千瓦": "kW", "兆瓦": "MW", "万千瓦": "万kW"}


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
    if value < 0:
        raise ValueError("数值不能为负")
    return value


def read_rows(filename: str, content: bytes) -> list[dict[str, Any]]:
    def normalize(fieldnames: list[Any] | None) -> list[str]:
        names = [str(value or "").strip().lstrip("\ufeff") for value in (fieldnames or [])]
        mapped = [HEADER_ALIASES.get(name) for name in names]
        if mapped != HEADERS:
            raise ValueError("模板字段不完整或顺序错误，请使用页面下载的中文模板")
        return mapped

    if filename.lower().endswith(".csv"):
        reader = csv.DictReader(io.StringIO(content.decode("utf-8-sig")))
        mapped = normalize(reader.fieldnames)
        return [{canonical: row.get(source) for canonical, source in zip(mapped, reader.fieldnames or [])} for row in reader]
    if filename.lower().endswith(".xlsx"):
        workbook = load_workbook(io.BytesIO(content), read_only=True, data_only=True)
        sheet = workbook["导入数据"] if "导入数据" in workbook.sheetnames else workbook.active
        rows = list(sheet.values)
        if not rows:
            raise ValueError("模板没有表头")
        mapped = normalize(list(rows[0]))
        return [dict(zip(mapped, row)) for row in rows[1:] if any(v not in (None, "") for v in row)]
    raise ValueError("只支持 .csv 或 .xlsx 文件")


class DatasetService:
    async def import_file(self, session: AsyncSession, filename: str, content: bytes, operator_id: str | None = None) -> dict[str, Any]:
        digest = hashlib.sha256(content).hexdigest()
        duplicate = (await session.execute(text("SELECT batch_id FROM power_analysis.import_batch WHERE file_sha256=:digest"), {"digest": digest})).mappings().first()
        if duplicate:
            return {"batch_id": duplicate["batch_id"], "status": "DUPLICATE", "total_rows": 0, "inserted_rows": 0, "updated_rows": 0, "error_count": 1, "errors": [{"error_code": "DUPLICATE_FILE", "message": "文件已导入"}]}
        errors: list[dict[str, Any]] = []
        try:
            rows = read_rows(filename, content)
        except ValueError as exc:
            rows, errors = [], [{"row_no": 1, "field_name": "header", "error_code": "INVALID_FILE", "message": str(exc)}]
        if not rows and not errors:
            errors.append({"row_no": 2, "field_name": "row", "error_code": "EMPTY_FILE", "message": "文件没有可导入的数据行"})
        batch = (await session.execute(text("""
            INSERT INTO power_analysis.import_batch(file_name,file_sha256,file_size_bytes,status,operator_id,total_rows)
            VALUES (:filename,:digest,:size,'VALIDATING',:operator,:total) RETURNING batch_id
        """), {"filename": filename, "digest": digest, "size": len(content), "operator": operator_id, "total": len(rows)})).scalar_one()
        regions = set((await session.execute(text("SELECT region_code FROM power_analysis.dim_region WHERE active"))).scalars())
        industries = set((await session.execute(text("SELECT industry_code FROM power_analysis.dim_industry WHERE active AND selectable"))).scalars())
        normalized: list[dict[str, Any]] = []
        seen: set[tuple[Any, ...]] = set()
        points: dict[tuple[Any, ...], set[str]] = {}
        as_of = date.today() - timedelta(days=1)
        for row_no, row in enumerate(rows, 2):
            try:
                metric, region, industry, unit = (str(row.get(key) or "").strip() for key in ("metric_type", "region_code", "industry_code", "unit"))
                unit = UNIT_ALIASES.get(unit, unit)
                stat_date, point = _date(row.get("stat_date")), _time(row.get("time_point"))
                if metric not in {"energy", "load"} or not region or not industry or not unit:
                    raise ValueError("指标、地区、行业和单位均为必填")
                expected_unit = "kWh" if metric == "energy" else "MW"
                if unit != expected_unit:
                    raise ValueError(f"{metric} 指标单位必须为 {expected_unit}")
                if region not in regions or industry not in industries:
                    raise ValueError("地区或行业编码不存在、已停用或不可导入")
                if stat_date > as_of:
                    raise ValueError("日期不得晚于当前日期前一天")
                if metric == "load" and point is None:
                    raise ValueError("负荷必须填写时间点")
                if metric == "energy" and point is not None:
                    raise ValueError("用电量不能填写时间点")
                key = (metric, stat_date, region, industry, point, unit)
                if key in seen:
                    raise ValueError("文件内业务键重复")
                seen.add(key)
                if metric == "load":
                    points.setdefault((stat_date, region, industry, unit), set()).add(point)
                normalized.append({"metric": metric, "date": stat_date, "point": point, "region": region, "industry": industry, "unit": unit, "value": _value(row.get("value")), "row_no": row_no})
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
                    ON CONFLICT(stat_date,region_code,industry_code,unit) DO UPDATE SET value=EXCLUDED.value,batch_id=EXCLUDED.batch_id,source_row_no=EXCLUDED.source_row_no,imported_at=now()
                    RETURNING (xmax = 0) AS inserted
                """), item | {"batch": batch})
            else:
                result = await session.execute(text("""
                    INSERT INTO power_analysis.fact_load_15m(stat_date,time_point,region_code,industry_code,value,unit,batch_id,source_row_no)
                    VALUES (:date,:point,:region,:industry,:value,:unit,:batch,:row)
                    ON CONFLICT(stat_date,time_point,region_code,industry_code,unit) DO UPDATE SET value=EXCLUDED.value,batch_id=EXCLUDED.batch_id,source_row_no=EXCLUDED.source_row_no,imported_at=now()
                    RETURNING (xmax = 0) AS inserted
                """), item | {"batch": batch})
            if result.scalar_one():
                inserted += 1
            else:
                updated += 1
        await session.execute(text("UPDATE power_analysis.import_batch SET status='SUCCEEDED',inserted_rows=:inserted,updated_rows=:updated,finished_at=now() WHERE batch_id=:batch"), {"inserted": inserted, "updated": updated, "batch": batch})
        return {"batch_id": batch, "status": "SUCCEEDED", "total_rows": len(rows), "inserted_rows": inserted, "updated_rows": updated, "error_count": 0, "errors": []}

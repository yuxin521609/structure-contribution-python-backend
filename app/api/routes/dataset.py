import logging
from hmac import compare_digest

from fastapi import APIRouter, Depends, File, Header, HTTPException, Query, UploadFile
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.config import settings
from app.db.session import get_db
from app.modules.dataset.service import DatasetService

router = APIRouter(prefix="/dataset", tags=["dataset"])
service = DatasetService()
logger = logging.getLogger(__name__)


@router.post("/import")
async def import_data(file: UploadFile = File(...), operator_id: str | None = Query(None, max_length=128), x_import_key: str | None = Header(None, alias="X-Import-Key"), session: AsyncSession = Depends(get_db)):  # noqa: B008
    if settings.app_env == "production" and (
        not settings.import_api_key
        or not x_import_key
        or not compare_digest(x_import_key, settings.import_api_key)
    ):
        raise HTTPException(status_code=401, detail="导入接口需要有效的内网密钥")
    if len(file.filename) > 255:
        raise HTTPException(status_code=400, detail="filename cannot exceed 255 characters")
    if not file.filename:
        raise HTTPException(status_code=400, detail="缺少文件名")
    content = await file.read(settings.max_import_bytes + 1)
    if len(content) > settings.max_import_bytes:
        raise HTTPException(status_code=413, detail=f"文件不能超过 {settings.max_import_bytes // (1024 * 1024)} MB")
    try:
        async with session.begin():
            return await service.import_file(session, file.filename, content, operator_id)
    except HTTPException:
        raise
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=f"导入失败：{exc}") from exc
    except Exception as exc:
        logger.exception("dataset import failed")
        raise HTTPException(status_code=500, detail="导入失败，数据库操作未完成") from exc


@router.get("/batches")
async def list_batches(limit: int = Query(20, ge=1, le=100), x_import_key: str | None = Header(None, alias="X-Import-Key"), session: AsyncSession = Depends(get_db)):  # noqa: B008
    if settings.app_env == "production" and (
        not settings.import_api_key
        or not x_import_key
        or not compare_digest(x_import_key, settings.import_api_key)
    ):
        raise HTTPException(status_code=401, detail="有效的内网导入密钥是必需的")
    from sqlalchemy import text

    result = await session.execute(text("""
        SELECT batch_id,file_name,file_sha256,status,operator_id,total_rows,inserted_rows,updated_rows,error_count,started_at,finished_at
        FROM power_analysis.import_batch ORDER BY batch_id DESC LIMIT :limit
    """), {"limit": limit})
    return {"items": [dict(row) for row in result.mappings().all()]}

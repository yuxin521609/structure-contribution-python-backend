from fastapi import APIRouter, Depends, File, HTTPException, Query, UploadFile
from sqlalchemy.ext.asyncio import AsyncSession

from app.db.session import get_db
from app.modules.dataset.service import DatasetService

router = APIRouter(prefix="/dataset", tags=["dataset"])
service = DatasetService()


@router.post("/import")
async def import_data(file: UploadFile = File(...), operator_id: str | None = Query(None), session: AsyncSession = Depends(get_db)):  # noqa: B008
    if not file.filename:
        raise HTTPException(status_code=400, detail="缺少文件名")
    content = await file.read()
    try:
        async with session.begin():
            return await service.import_file(session, file.filename, content, operator_id)
    except Exception as exc:
        raise HTTPException(status_code=400, detail=f"导入失败：{exc}") from exc


@router.get("/batches")
async def list_batches(limit: int = Query(20, ge=1, le=100), session: AsyncSession = Depends(get_db)):  # noqa: B008
    from sqlalchemy import text

    result = await session.execute(text("""
        SELECT batch_id,file_name,file_sha256,status,operator_id,total_rows,inserted_rows,updated_rows,error_count,started_at,finished_at
        FROM power_analysis.import_batch ORDER BY batch_id DESC LIMIT :limit
    """), {"limit": limit})
    return {"items": [dict(row) for row in result.mappings().all()]}

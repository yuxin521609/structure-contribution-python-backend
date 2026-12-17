from fastapi import APIRouter, Depends, HTTPException
from sqlalchemy.ext.asyncio import AsyncSession

from app.db.session import get_db
from app.modules.dictionary.service import DictionaryService

router = APIRouter(prefix="/dictionaries", tags=["dictionary"])
service = DictionaryService()


@router.get("/{kind}")
async def get_dictionary(kind: str, parent_code: str | None = None, session: AsyncSession = Depends(get_db)) -> dict:  # noqa: B008
    try:
        return {"items": await service.list(session, kind, parent_code)}
    except ValueError as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc

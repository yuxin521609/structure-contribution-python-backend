from fastapi import APIRouter

from app.api.routes import analysis, dataset, dictionary, health, periods

api_router = APIRouter()
api_router.include_router(health.router)
api_router.include_router(analysis.router)
api_router.include_router(dictionary.router)
api_router.include_router(periods.router)
api_router.include_router(dataset.router)

from functools import lru_cache
from typing import Literal

from pydantic import Field, field_validator, model_validator
from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    app_name: str = "结构贡献分析后端"
    app_version: str = "0.1.0"
    app_env: Literal["development", "test", "production"] = "development"
    backend_host: str = "0.0.0.0"
    backend_port: int = Field(default=8000, ge=1, le=65535)
    database_url: str = "postgresql+asyncpg://structure_contribution_app:change-me@127.0.0.1:5432/structure_contribution"
    redis_url: str = "redis://localhost:6379/0"
    cors_origins: list[str] = ["http://localhost:5173"]
    log_level: str = "info"
    business_timezone: str = "Asia/Shanghai"
    max_import_bytes: int = Field(default=50 * 1024 * 1024, ge=1)
    max_import_rows: int = Field(default=100_000, ge=1, le=1_000_000)
    max_import_expanded_rows: int = Field(default=500_000, ge=1, le=2_000_000)
    db_command_timeout: int = Field(default=30, ge=5, le=300)
    import_api_key: str | None = None

    model_config = SettingsConfigDict(env_file=".env", env_file_encoding="utf-8", extra="ignore")

    @field_validator("cors_origins", mode="before")
    @classmethod
    def parse_cors_origins(cls, value: object) -> list[str]:
        if isinstance(value, str):
            return [item.strip() for item in value.split(",") if item.strip()]
        return value  # type: ignore[return-value]

    @model_validator(mode="after")
    def validate_production(self) -> "Settings":
        placeholders = ("change-me", "REPLACE_WITH", "structure_local_dev")
        if self.app_env == "production" and any(value in self.database_url for value in placeholders):
            raise ValueError("生产环境必须配置真实的 PostgreSQL DATABASE_URL")
        if self.app_env == "production" and not self.import_api_key:
            raise ValueError("生产环境必须配置 IMPORT_API_KEY")
        return self


@lru_cache
def get_settings() -> Settings:
    return Settings()


settings = get_settings()

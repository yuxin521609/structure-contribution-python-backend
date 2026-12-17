from typing import Any

from pydantic import BaseModel


class DictionaryResponse(BaseModel):
    items: list[dict[str, Any]]

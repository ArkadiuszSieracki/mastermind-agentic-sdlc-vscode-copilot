from __future__ import annotations

from pydantic import BaseModel


class DiffItemModel(BaseModel):
    stage: str
    field: str
    a: object | None
    b: object | None


class DiffModel(BaseModel):
    same: bool
    differences: list[DiffItemModel]

from __future__ import annotations

from pydantic import BaseModel


class TimelineEventModel(BaseModel):
    stage: str
    timestamp: str
    data: dict


class TimelineModel(BaseModel):
    trace_id: str
    skill_name: str
    events: list[TimelineEventModel]

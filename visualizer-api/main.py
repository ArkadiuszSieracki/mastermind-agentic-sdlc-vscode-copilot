from __future__ import annotations

from pathlib import Path
import sys

from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware

from api.behavior import router as behavior_router
from api.diff import router as diff_router
from api.golden import router as golden_router
from api.timeline import router as timeline_router


app = FastAPI(title="Visualizer API", version="2.0.0")

app.add_middleware(
    CORSMiddleware,
    allow_origins=[
        "http://localhost:5173",
        "http://127.0.0.1:5173",
    ],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)

app.include_router(timeline_router)
app.include_router(diff_router)
app.include_router(golden_router)
app.include_router(behavior_router)
app.include_router(timeline_router, prefix="/api")
app.include_router(diff_router, prefix="/api")
app.include_router(golden_router, prefix="/api")
app.include_router(behavior_router, prefix="/api")


@app.get("/api/cases")
def get_cases() -> dict[str, object]:
    repo_root = Path(__file__).resolve().parents[1]
    runtime_root = repo_root / "mastermind-mcp"
    if str(runtime_root) not in sys.path:
        sys.path.insert(0, str(runtime_root))
    if str(runtime_root / "src") not in sys.path:
        sys.path.insert(0, str(runtime_root / "src"))

    from mastermind_mcp.golden import iter_cases

    return {"cases": iter_cases()}


@app.get("/cases")
def get_cases_plain() -> dict[str, object]:
    return get_cases()

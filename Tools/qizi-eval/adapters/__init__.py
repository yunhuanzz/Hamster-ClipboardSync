"""Engine adapter registry for qizi-eval.

Wave 1 uses `librime` (v0.5.6-octagram).
Wave 2 plugs in `qizi-t9-core` via the same `EngineAdapter` contract.
"""

from __future__ import annotations

from pathlib import Path
from typing import Any

from .base import Candidate, EngineAdapter, StepResult
from .librime_adapter import LibrimeAdapter
from .qizi_t9_core_adapter import QiziT9CoreAdapter

__all__ = [
    "Candidate",
    "EngineAdapter",
    "StepResult",
    "LibrimeAdapter",
    "QiziT9CoreAdapter",
    "create_adapter",
]


def create_adapter(engine: str, env_dir: Path | str, **kwargs: Any) -> EngineAdapter:
    engine_norm = engine.strip().lower()
    if engine_norm in ("librime", "librime-t9"):
        return LibrimeAdapter(env_dir=env_dir, **kwargs)
    if engine_norm in ("qizi-t9-core", "qizi_t9_core"):
        return QiziT9CoreAdapter(env_dir=env_dir, **kwargs)
    raise ValueError(f"Unknown engine adapter: {engine!r}")

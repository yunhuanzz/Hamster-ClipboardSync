"""Engine adapter registry for qizi-eval.

Wave 1 uses `librime` (v0.5.6-octagram).
Wave 2 plugs in `qizi-t9-core` via the same `EngineAdapter` contract.
"""

from __future__ import annotations

from pathlib import Path
from typing import Any

from .base import Candidate, EngineAdapter, StepResult
from .librime_adapter import LibrimeAdapter

__all__ = ["Candidate", "EngineAdapter", "StepResult", "LibrimeAdapter", "create_adapter"]


def create_adapter(engine: str, env_dir: Path | str, **kwargs: Any) -> EngineAdapter:
    engine_norm = engine.strip().lower()
    if engine_norm in ("librime", "librime-t9"):
        return LibrimeAdapter(env_dir=env_dir, **kwargs)
    if engine_norm in ("qizi-t9-core", "qizi_t9_core"):
        raise NotImplementedError(
            "QiziT9CoreAdapter will be wired in Wave 2 / PR-6 using this exact EngineAdapter interface."
        )
    raise ValueError(f"Unknown engine adapter: {engine!r}")

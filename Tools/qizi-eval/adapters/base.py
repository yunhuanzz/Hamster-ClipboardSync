"""Abstract Engine Adapter interface for qizi-eval.

Keeping all engine interaction behind `EngineAdapter` ensures Wave 1 runs on the
real `librime` (v0.5.6-octagram) decoding pipeline while Wave 2 can swap in
`QiziT9Core` with zero changes to the simulator, metrics, or CI gate.
"""

from __future__ import annotations

from abc import ABC, abstractmethod
from dataclasses import dataclass, field
from typing import Any, Dict, List


@dataclass
class Candidate:
    index: int
    text: str
    comment: str = ""
    match_kind: str = ""


@dataclass
class StepResult:
    handled: bool
    latency_us: int
    commit_text: str = ""
    input_keys: str = ""
    preedit: str = ""
    highlighted_index: int = 0
    candidates: List[Candidate] = field(default_factory=list)
    sel_start: int = 0
    sel_end: int = 0
    cursor_pos: int = 0
    extra: Dict[str, Any] = field(default_factory=dict)


class EngineAdapter(ABC):
    """Unified interface for T9 input engines (librime now, QiziT9Core in Wave 2)."""

    @property
    @abstractmethod
    def name(self) -> str:
        """Short engine identifier (e.g. 'librime', 'qizi-t9-core')."""

    @property
    @abstractmethod
    def version(self) -> str:
        """Engine/model version label (e.g. 'v0.5.6-octagram')."""

    @abstractmethod
    def reset(self) -> None:
        """Clear current composition state without touching persistent userdb."""

    @abstractmethod
    def push_digit(self, digit: str, limit: int = 20) -> StepResult:
        """Feed a single T9 digit ('2'..'9') and return candidates + native latency."""

    @abstractmethod
    def push_key(self, key: str, limit: int = 20) -> StepResult:
        """Feed a general key ('a'..'z', '0'..'9', ' ', etc.) and return step result."""

    @abstractmethod
    def backspace(self, limit: int = 20) -> StepResult:
        """Send backspace key and return updated state."""

    @abstractmethod
    def select_candidate(self, index: int, limit: int = 20) -> StepResult:
        """Select 0-based candidate index across the candidate list."""

    @abstractmethod
    def lock_syllable(self, pos: int, count: int, syllable: str, limit: int = 20) -> StepResult:
        """Lock span [pos, pos+count) to exact pinyin syllable (left sidebar lock)."""

    @abstractmethod
    def replace_input(self, text: str, limit: int = 20) -> StepResult:
        """Replace entire composition input in one shot."""

    @abstractmethod
    def commit(self, limit: int = 20) -> StepResult:
        """Commit current composition and return committed text."""

    def undo_last_commit(self, limit: int = 20) -> StepResult:
        """Attempt atomic post-commit undo (including rolling back learned frequency).

        Engines without atomic commit-learning rollback (such as librime) fall back
        to a plain backspace and flag `extra['atomic_undo_supported'] = False`.
        """
        res = self.backspace(limit=limit)
        res.extra["atomic_undo_supported"] = False
        return res

    @abstractmethod
    def get_state(self, limit: int = 20) -> StepResult:
        """Read current composition & candidate list without mutating state."""

    def set_option(self, name: str, value: bool) -> None:
        """Toggle an engine option (e.g. ascii_mode or fuzzy_pinyin) if supported."""

    def clear_cache(self) -> None:
        """Clear transient query/lattice caches."""

    def fresh_session(self, wipe_userdb: bool = False) -> None:
        """Reset session; if wipe_userdb=True, also clear learned user history."""
        self.reset()

    @abstractmethod
    def close(self) -> None:
        """Release underlying engine resources."""

    def __enter__(self) -> "EngineAdapter":
        return self

    def __exit__(self, exc_type, exc_val, exc_tb) -> None:
        self.close()

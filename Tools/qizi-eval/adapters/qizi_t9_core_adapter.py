"""Real QiziT9Core (C++17) EngineAdapter backed by qizi_t9_core_bridge."""

from __future__ import annotations

import json
import subprocess
from pathlib import Path
from typing import Any, Dict, List, Optional

from .base import Candidate, EngineAdapter, StepResult

SCRIPT_DIR = Path(__file__).resolve().parent
EVAL_DIR = SCRIPT_DIR.parent
DEFAULT_CACHE_DIR = EVAL_DIR / ".cache"


class QiziT9CoreAdapter(EngineAdapter):
    """Drives the compiled C++17 qizi_t9_core_bridge linked against libqizi_t9_core.a."""

    def __init__(
        self,
        env_dir: Path | str = DEFAULT_CACHE_DIR,
        version_label: str = "qizi-t9-core-v1",
        core_dict_path: Optional[Path | str] = None,
        fallback_dict_path: Optional[Path | str] = None,
        kenlm_path: Optional[Path | str] = None,
        bridge_bin: Optional[Path | str] = None,
        user_db_mode: str = "ro",
        enable_1edit: bool = True,
        fuzzy_flags: int = 0,
    ) -> None:
        self._version_label = version_label
        cache_dir = Path(env_dir).resolve()
        # Allow callers passing legacy .tmp/qizi-eval-env while keeping official .cache defaults.
        if not (cache_dir / "qizi_core.qdict").is_file() and (DEFAULT_CACHE_DIR / "qizi_core.qdict").is_file():
            cache_dir = DEFAULT_CACHE_DIR.resolve()

        self._core_dict = Path(core_dict_path).resolve() if core_dict_path else (cache_dir / "qizi_core.qdict")
        self._fallback_dict = (
            Path(fallback_dict_path).resolve() if fallback_dict_path else (cache_dir / "qizi_fallback.qdict")
        )
        self._kenlm = Path(kenlm_path).resolve() if kenlm_path else (cache_dir / "qizi_chat.klm")
        self._bridge_bin = (
            Path(bridge_bin).resolve()
            if bridge_bin
            else (cache_dir / "build-qizi-t9-core" / "qizi_t9_core_bridge")
        )

        for label, p in (
            ("qizi_t9_core_bridge", self._bridge_bin),
            ("qizi_core.qdict", self._core_dict),
            ("qizi_fallback.qdict", self._fallback_dict),
            ("qizi_chat.klm", self._kenlm),
        ):
            if not p.is_file():
                raise FileNotFoundError(
                    f"Required QiziT9Core asset missing ({label}): {p}. "
                    "Build bridge with `bash Tools/qizi-eval/build_qizi_t9_core_linux.sh` "
                    "and ensure official .qdict + .klm are present in Tools/qizi-eval/.cache/."
                )

        self._user_db_mode = user_db_mode
        self._enable_1edit = enable_1edit
        self._fuzzy_flags = int(fuzzy_flags)
        self._proc: Optional[subprocess.Popen[str]] = None
        self.capabilities: Dict[str, Any] = {}
        self._start_bridge()

    @property
    def name(self) -> str:
        return "qizi-t9-core"

    @property
    def version(self) -> str:
        return self._version_label

    def _start_bridge(self) -> None:
        self._proc = subprocess.Popen(
            [str(self._bridge_bin)],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            encoding="utf-8",
            bufsize=1,
        )
        init_cmd = (
            f"INIT\t{self._core_dict}\t{self._fallback_dict}\t{self._kenlm}"
            f"\t{self._user_db_mode}\t{1 if self._enable_1edit else 0}\t{self._fuzzy_flags}"
        )
        resp = self._send(init_cmd)
        self.capabilities = {
            "user_db_mode": resp.get("user_db_mode", self._user_db_mode),
            "enable_1edit": bool(resp.get("enable_1edit", self._enable_1edit)),
            "fuzzy_flags": int(resp.get("fuzzy_flags", self._fuzzy_flags)),
            "atomic_undo": True,
        }

    def _send(self, command: str) -> Dict[str, Any]:
        if self._proc is None or self._proc.stdin is None or self._proc.stdout is None:
            raise RuntimeError("qizi_t9_core_bridge process is not running")
        self._proc.stdin.write(command + "\n")
        self._proc.stdin.flush()
        line = self._proc.stdout.readline()
        if not line:
            stderr_out = self._proc.stderr.read() if self._proc.stderr else ""
            raise RuntimeError(f"qizi_t9_core_bridge exited unexpectedly. stderr:\n{stderr_out}")
        data = json.loads(line)
        if not data.get("ok", False):
            raise RuntimeError(f"qizi_t9_core_bridge command failed ({command!r}): {data}")
        return data

    @staticmethod
    def _to_step_result(data: Dict[str, Any]) -> StepResult:
        cands: List[Candidate] = []
        for c in data.get("candidates", []):
            kind = f"b{c.get('bucket', 0)}"
            if c.get("used_1edit"):
                kind += ":1edit"
            if c.get("used_fuzzy"):
                kind += ":fuzzy"
            if c.get("is_fallback"):
                kind += ":fb"
            cands.append(
                Candidate(
                    index=int(c["index"]),
                    text=str(c["text"]),
                    comment=str(c.get("comment", "")),
                    match_kind=kind,
                )
            )
        extra: Dict[str, Any] = {
            "decode_cost_us": int(data.get("decode_cost_us", 0)),
            "hit_soft_budget": bool(data.get("hit_soft_budget", False)),
            "hit_hard_cutoff": bool(data.get("hit_hard_cutoff", False)),
            "effect": str(data.get("effect", "")),
            "state": str(data.get("state", "")),
            "total_candidates": int(data.get("total_candidates", len(cands))),
            "userdb_rolled_back": bool(data.get("userdb_rolled_back", False)),
            "raw_candidates": data.get("candidates", []),
        }
        return StepResult(
            handled=bool(data.get("handled", False)),
            latency_us=int(data.get("latency_us", 0)),
            commit_text=str(data.get("commit", "")),
            input_keys=str(data.get("input", "")),
            preedit=str(data.get("preedit", "")),
            highlighted_index=int(data.get("highlighted", 0)),
            candidates=cands,
            sel_start=int(data.get("sel_start", 0)),
            sel_end=int(data.get("sel_end", 0)),
            cursor_pos=int(data.get("cursor_pos", 0)),
            extra=extra,
        )

    def reset(self) -> None:
        self._send("RESET")

    def push_digit(self, digit: str, limit: int = 20) -> StepResult:
        if len(digit) != 1 or digit not in "23456789":
            raise ValueError(f"Expected T9 digit '2'..'9', got {digit!r}")
        return self._to_step_result(self._send(f"DIGIT\t{digit}\t{limit}"))

    def push_key(self, key: str, limit: int = 20) -> StepResult:
        if key == "BackSpace":
            return self.backspace(limit=limit)
        if key in ("Return", "\n", "\r"):
            return self.commit(limit=limit)
        if key == "Escape":
            self.reset()
            return self.get_state(limit=limit)
        if key == "'":
            return self._to_step_result(self._send(f"SEP\t{limit}"))
        if len(key) == 1:
            return self._to_step_result(self._send(f"LITERAL\t{key}\t{limit}"))
        raise ValueError(f"Unsupported key token: {key!r}")

    def backspace(self, limit: int = 20) -> StepResult:
        return self._to_step_result(self._send(f"BACKSPACE\t{limit}"))

    def select_candidate(self, index: int, limit: int = 20) -> StepResult:
        return self._to_step_result(self._send(f"SELECT\t{index}\t{limit}"))

    def lock_syllable(self, pos: int, count: int, syllable: str, limit: int = 20) -> StepResult:
        return self._to_step_result(self._send(f"LOCK\t{pos}\t{count}\t{syllable}\t{limit}"))

    def replace_input(self, text: str, limit: int = 20) -> StepResult:
        return self._to_step_result(self._send(f"REPLACE\t{text}\t{limit}"))

    def commit(self, limit: int = 20) -> StepResult:
        return self._to_step_result(self._send(f"COMMIT\t{limit}"))

    def undo_last_commit(self, limit: int = 20) -> StepResult:
        res = self._to_step_result(self._send(f"UNDO\t{limit}"))
        res.extra["atomic_undo_supported"] = (
            res.extra.get("effect") == "undo_committed"
            and bool(res.extra.get("userdb_rolled_back", False))
        )
        return res

    def get_state(self, limit: int = 20) -> StepResult:
        return self._to_step_result(self._send(f"STATE\t{limit}"))

    def set_option(self, name: str, value: bool | int) -> None:
        v = int(value) if isinstance(value, bool) else int(value)
        self._send(f"SET_OPT\t{name}\t{v}")

    def clear_cache(self) -> None:
        self.reset()

    def fresh_session(self, wipe_userdb: bool = False, user_db_mode: Optional[str] = None) -> None:
        mode = user_db_mode if user_db_mode is not None else ("rw" if wipe_userdb else self._user_db_mode)
        self._user_db_mode = mode
        self._send(f"FRESH_SESSION\t{1 if wipe_userdb else 0}\t{mode}")

    def check_zero_cross_talk(self, corpus_path: Path | str) -> Dict[str, Any]:
        return self._send(f"CHECK_ZERO_CROSS_TALK\t{Path(corpus_path).resolve()}")

    def _stop_bridge(self) -> None:
        if self._proc is not None:
            try:
                if self._proc.stdin:
                    self._proc.stdin.write("QUIT\n")
                    self._proc.stdin.flush()
                self._proc.wait(timeout=3)
            except Exception:
                self._proc.kill()
            finally:
                self._proc = None

    def close(self) -> None:
        self._stop_bridge()

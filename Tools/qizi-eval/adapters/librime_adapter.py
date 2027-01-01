"""Real librime (v0.5.6-octagram) EngineAdapter backed by C++ qizi_rime_bridge."""

from __future__ import annotations

import json
import os
import shutil
import subprocess
import tempfile
from pathlib import Path
from typing import Any, Dict, List, Optional

from .base import Candidate, EngineAdapter, StepResult

XK_BACKSPACE = 0xFF08
XK_RETURN = 0xFF0D
XK_ESCAPE = 0xFF1B
XK_SPACE = 0x0020


def _key_to_x11(key: str) -> int:
    if key == "BackSpace":
        return XK_BACKSPACE
    if key in ("Return", "\n", "\r"):
        return XK_RETURN
    if key == "Escape":
        return XK_ESCAPE
    if key == " ":
        return XK_SPACE
    if len(key) == 1:
        return ord(key)
    raise ValueError(f"Unsupported key token: {key!r}")


class LibrimeAdapter(EngineAdapter):
    """Drives the compiled C++ qizi_rime_bridge linked against librime v0.5.6-octagram."""

    def __init__(
        self,
        env_dir: Path | str,
        schema_id: str = "t9",
        version_label: str = "v0.5.6-octagram",
    ) -> None:
        self._env_dir = Path(env_dir).resolve()
        self._schema_id = schema_id
        self._version_label = version_label

        self._bridge_bin = self._env_dir / "dist/bin/qizi_rime_bridge"
        self._lib_dir = self._env_dir / "dist/lib"
        self._shared_dir = self._env_dir / "shared_data"
        self._template_user_dir = self._env_dir / "user_data"

        if not self._bridge_bin.is_file():
            raise FileNotFoundError(
                f"qizi_rime_bridge not found at {self._bridge_bin}. "
                "Run `bash Tools/qizi-eval/build_librime_linux.sh` first."
            )

        self._tmp_root = Path(tempfile.mkdtemp(prefix="qizi_eval_rime_"))
        self._user_dir = self._tmp_root / "user_data"
        self._log_dir = self._tmp_root / "logs"
        self._log_dir.mkdir(parents=True, exist_ok=True)
        self._prepare_isolated_user_dir()

        self._proc: Optional[subprocess.Popen[str]] = None
        self.capabilities: Dict[str, Any] = {}
        self._start_bridge()

    @property
    def name(self) -> str:
        return "librime"

    @property
    def version(self) -> str:
        return self._version_label

    def _prepare_isolated_user_dir(self) -> None:
        """Create a fast symlink overlay of prebuilt Rime user_data with fresh writable userdb."""
        if self._user_dir.exists():
            shutil.rmtree(self._user_dir)
        self._user_dir.mkdir(parents=True, exist_ok=True)
        for entry in self._template_user_dir.iterdir():
            # Never symlink existing userdb or lock files; keep writable userdb isolated.
            if entry.name.endswith(".userdb") or entry.name in ("installation.yaml", "user.yaml"):
                continue
            dst = self._user_dir / entry.name
            os.symlink(entry, dst)

    def _start_bridge(self) -> None:
        env = os.environ.copy()
        ld_path = str(self._lib_dir)
        if env.get("LD_LIBRARY_PATH"):
            ld_path = f"{ld_path}:{env['LD_LIBRARY_PATH']}"
        env["LD_LIBRARY_PATH"] = ld_path

        self._proc = subprocess.Popen(
            [str(self._bridge_bin)],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            encoding="utf-8",
            bufsize=1,
            env=env,
        )
        resp = self._send(
            f"INIT\t{self._shared_dir}\t{self._user_dir}\t{self._schema_id}\t{self._log_dir}"
        )
        if not resp.get("ok"):
            raise RuntimeError(f"Failed to initialize librime bridge: {resp}")
        self.capabilities = {
            "has_lock_span": bool(resp.get("has_lock_span", False)),
            "has_clear_cache": bool(resp.get("has_clear_cache", False)),
            "schema": resp.get("schema", self._schema_id),
        }

    def _send(self, command: str) -> Dict[str, Any]:
        if self._proc is None or self._proc.stdin is None or self._proc.stdout is None:
            raise RuntimeError("qizi_rime_bridge process is not running")
        self._proc.stdin.write(command + "\n")
        self._proc.stdin.flush()
        line = self._proc.stdout.readline()
        if not line:
            stderr_out = self._proc.stderr.read() if self._proc.stderr else ""
            raise RuntimeError(f"qizi_rime_bridge exited unexpectedly. stderr:\n{stderr_out}")
        data = json.loads(line)
        if not data.get("ok", False):
            raise RuntimeError(f"qizi_rime_bridge command failed ({command!r}): {data}")
        return data

    @staticmethod
    def _to_step_result(data: Dict[str, Any]) -> StepResult:
        cands = [
            Candidate(
                index=int(c["index"]),
                text=str(c["text"]),
                comment=str(c.get("comment", "")),
            )
            for c in data.get("candidates", [])
        ]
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
        )

    def reset(self) -> None:
        self._send("RESET")

    def push_digit(self, digit: str, limit: int = 20) -> StepResult:
        if len(digit) != 1 or digit not in "23456789":
            raise ValueError(f"Expected T9 digit '2'..'9', got {digit!r}")
        return self._to_step_result(self._send(f"KEY\t{ord(digit)}\t0\t{limit}"))

    def push_key(self, key: str, limit: int = 20) -> StepResult:
        kc = _key_to_x11(key)
        return self._to_step_result(self._send(f"KEY\t{kc}\t0\t{limit}"))

    def backspace(self, limit: int = 20) -> StepResult:
        return self._to_step_result(self._send(f"KEY\t{XK_BACKSPACE}\t0\t{limit}"))

    def select_candidate(self, index: int, limit: int = 20) -> StepResult:
        return self._to_step_result(self._send(f"SELECT\t{index}\t{limit}"))

    def lock_syllable(self, pos: int, count: int, syllable: str, limit: int = 20) -> StepResult:
        return self._to_step_result(self._send(f"LOCK\t{pos}\t{count}\t{syllable}\t{limit}"))

    def replace_input(self, text: str, limit: int = 20) -> StepResult:
        return self._to_step_result(self._send(f"REPLACE\t{text}\t{limit}"))

    def commit(self, limit: int = 20) -> StepResult:
        return self._to_step_result(self._send(f"COMMIT\t{limit}"))

    def get_state(self, limit: int = 20) -> StepResult:
        return self._to_step_result(self._send(f"STATE\t{limit}"))

    def set_option(self, name: str, value: bool) -> None:
        self._send(f"SET_OPT\t{name}\t{1 if value else 0}")

    def clear_cache(self) -> None:
        self._send("CLEAR_CACHE")

    def fresh_session(self, wipe_userdb: bool = False) -> None:
        if wipe_userdb:
            self._stop_bridge()
            self._prepare_isolated_user_dir()
            self._start_bridge()
        else:
            self._send("FRESH_SESSION")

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
        if self._tmp_root.exists():
            shutil.rmtree(self._tmp_root, ignore_errors=True)

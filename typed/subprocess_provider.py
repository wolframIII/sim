"""Bounded local subprocess adapter returning typed results; no network or JSON."""
from dataclasses import dataclass
from pathlib import Path
import os
import signal
import subprocess
import sys
from typing import Optional

WORKER = Path(__file__).with_name("fake_provider_worker.py")
DEADLINE_SECONDS = 0.6
ALLOWED_MODES = {"success", "delay", "error"}
ALLOWED_ROLES = {"Scene", "Character"}

@dataclass(frozen=True)
class ProviderResult:
    status: str
    proposal: Optional[dict] = None
    failure_code: Optional[str] = None
    child_reaped: bool = True


def _cleanup(proc: subprocess.Popen) -> bool:
    if proc.poll() is None:
        try:
            os.killpg(proc.pid, signal.SIGKILL)
        except ProcessLookupError:
            pass
        try:
            proc.communicate(timeout=1.0)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.communicate()
    return proc.poll() is not None


def complete(mode: str, role: str, turn: int, recipient: str) -> ProviderResult:
    if mode not in ALLOWED_MODES or role not in ALLOWED_ROLES:
        return ProviderResult("error", failure_code="invalid_request")
    if not isinstance(turn, int) or turn < 1 or "\t" in recipient or "\n" in recipient:
        return ProviderResult("error", failure_code="invalid_request")
    argv = [sys.executable, str(WORKER), "--mode", mode, "--role", role]
    try:
        proc = subprocess.Popen(argv, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                stderr=subprocess.PIPE, text=True, start_new_session=True,
                                close_fds=True)
    except OSError:
        return ProviderResult("error", failure_code="provider_unavailable")
    try:
        try:
            stdout, _stderr = proc.communicate(f"{turn}\t{recipient}\n", timeout=DEADLINE_SECONDS)
        except subprocess.TimeoutExpired:
            reaped = _cleanup(proc)
            return ProviderResult("timeout", failure_code="deadline_exceeded", child_reaped=reaped)
        if proc.returncode != 0:
            # stderr is deliberately discarded; it may contain private/raw diagnostics.
            return ProviderResult("error", failure_code="provider_error", child_reaped=proc.poll() is not None)
        fields = stdout.rstrip("\n").split("\t")
        if len(fields) != 5 or fields[0] != "OK":
            return ProviderResult("error", failure_code="invalid_response", child_reaped=proc.poll() is not None)
        kind, response_turn, character, text = fields[1:]
        try:
            parsed_turn = int(response_turn)
        except ValueError:
            return ProviderResult("error", failure_code="invalid_response", child_reaped=proc.poll() is not None)
        if parsed_turn != turn or not text or len(text) > 500:
            return ProviderResult("error", failure_code="invalid_response", child_reaped=proc.poll() is not None)
        proposal = {"version": 1, "kind": kind, "turn": turn, "text": text}
        if role == "Character":
            if character != recipient:
                return ProviderResult("error", failure_code="invalid_response", child_reaped=proc.poll() is not None)
            proposal["character"] = character
        return ProviderResult("success", proposal=proposal, child_reaped=proc.poll() is not None)
    finally:
        # Also reaps the child on parent-side parsing or I/O errors.
        _cleanup(proc)

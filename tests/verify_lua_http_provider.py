"""Runs the real Lua CLI through the DCBM adapter and loopback HTTP bridge."""
import json
import os
from pathlib import Path
import re
import sqlite3
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from typed.local_http_provider import LocalHTTPProvider, ProviderBridge

ROOT = Path(__file__).resolve().parents[1]
prompts = []
active = 0
max_active = 0
active_lock = threading.Lock()


class ModelFixture(BaseHTTPRequestHandler):
    def do_POST(self):
        global active, max_active
        assert self.path == "/completion"
        assert self.headers.get("Authorization") == "Bearer test-only-token"
        assert self.headers.get("Content-Type") == "application/json"
        size = int(self.headers["Content-Length"])
        request = json.loads(self.rfile.read(size))
        assert request == {"prompt": request["prompt"], "stream": False,
                            "temperature": 0, "n_predict": 32,
                            "stop": [".", "!", "?", "<|im_end|>"],
                            "grammar": 'root ::= [^<>\\n]+',
                            "cache_prompt": False}
        prompt = request["prompt"]
        with active_lock:
            active += 1
            max_active = max(max_active, active)
        try:
            prompts.append(prompt)
            if "SYNTHETIC_HTTP_TIMEOUT_TRIGGER" in prompt:
                time.sleep(0.35)
                return
            if "SYNTHETIC_HTTP_FAILURE_TRIGGER" in prompt:
                self.send_response(503)
                self.end_headers()
                self.wfile.write(b"SYNTHETIC_RAW_HTTP_DIAGNOSTIC_DO_NOT_PERSIST")
                return
            if "Write the next public café beat" in prompt:
                content = "Rain taps against the café windows."
            elif "You are Mina (" in prompt:
                content = "The rain makes this café feel cozy."
            elif "You are Ren (" in prompt:
                content = "At least the espresso is still trying."
            else:
                self.send_error(400)
                return
            raw = json.dumps({"content": content}).encode("utf-8")
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(raw)))
            self.end_headers()
            self.wfile.write(raw)
        except BrokenPipeError:
            pass
        finally:
            with active_lock:
                active -= 1

    def log_message(self, *_args):
        pass


server = ThreadingHTTPServer(("127.0.0.1", 0), ModelFixture)
server_thread = threading.Thread(target=server.serve_forever, daemon=True)
server_thread.start()
db_path = None
try:
    host, port = server.server_address
    provider = LocalHTTPProvider(f"http://{host}:{port}", "test-only-token", 0.15)
    with ProviderBridge(provider) as bridge:
        env = os.environ.copy()
        env["SCENESIM_PROVIDER_BRIDGE_URL"] = bridge.url
        commands = "\n".join([
            "/remember mina note=MINA_PRIVATE_HTTP_MARKER",
            "/remember ren note=REN_PRIVATE_HTTP_MARKER",
            "/dm mina MINA_CURRENT_HTTP_DM_MARKER",
            "/dm ren REN_CURRENT_HTTP_DM_MARKER",
            "/dm mina SYNTHETIC_HTTP_FAILURE_TRIGGER",
            "/dm ren SYNTHETIC_HTTP_TIMEOUT_TRIGGER",
            "/room PUBLIC_ROOM_REPLAY_CHECK",
            "/privacy",
            "/quit",
            "",
        ])
        run = subprocess.run(["/usr/bin/lua", "scripts/play_fixture.lua"], cwd=ROOT,
                             input=commands, text=True, capture_output=True,
                             timeout=20, env=env, check=False)
        assert run.returncode == 0, run.stderr
        assert "Provider: local HTTP provider through loopback bridge." in run.stdout
        assert "Mina: The rain makes this café feel cozy." in run.stdout
        assert "Ren: At least the espresso is still trying." in run.stdout
        assert "Mina: I am listening. Tell me a little more." in run.stdout
        assert "Ren: I would like to hear more about that." in run.stdout
        assert "café: mina is listening in the café." in run.stdout
        assert "PRIVACY PASS" in run.stdout
        assert "SYNTHETIC_RAW_HTTP_DIAGNOSTIC_DO_NOT_PERSIST" not in run.stdout + run.stderr
        match = re.search(r"SQLite session: (.+)", run.stdout)
        assert match, run.stdout
        db_path = Path(match.group(1))

    roles = ["Scene" if "Write the next public café beat" in prompt else
             ("Character:mina" if "You are Mina (" in prompt else "Character:ren")
             for prompt in prompts]
    assert roles == ["Scene", "Character:mina", "Character:ren",
                     "Character:mina", "Character:ren"], roles
    assert max_active == 1, f"provider calls overlapped: max={max_active}"
    assert "MINA_CURRENT_HTTP_DM_MARKER" not in prompts[0]
    assert "REN_CURRENT_HTTP_DM_MARKER" not in prompts[0]
    assert "SYNTHETIC_HTTP_FAILURE_TRIGGER" not in prompts[0]
    assert "SYNTHETIC_HTTP_TIMEOUT_TRIGGER" not in prompts[0]
    assert "MINA_PRIVATE_HTTP_MARKER" in prompts[1]
    assert "REN_PRIVATE_HTTP_MARKER" not in prompts[1]
    assert "REN_CURRENT_HTTP_DM_MARKER" in prompts[2]
    assert "REN_PRIVATE_HTTP_MARKER" in prompts[2]
    assert "MINA_PRIVATE_HTTP_MARKER" not in prompts[2]
    assert "MINA_PRIVATE_HTTP_MARKER" in prompts[3]
    assert "REN_PRIVATE_HTTP_MARKER" not in prompts[3]
    assert "SYNTHETIC_HTTP_FAILURE_TRIGGER" in prompts[3]
    assert "REN_PRIVATE_HTTP_MARKER" in prompts[4]
    assert "MINA_PRIVATE_HTTP_MARKER" not in prompts[4]
    assert "SYNTHETIC_HTTP_TIMEOUT_TRIGGER" in prompts[4]
    for prompt in (prompts[0],):
        assert "MINA_PRIVATE_HTTP_MARKER" not in prompt
        assert "REN_PRIVATE_HTTP_MARKER" not in prompt
    time.sleep(0.25)

    # A new Lua process reopens the canonical SQLite session after both provider failures.
    reopen = subprocess.run(["/usr/bin/lua", "scripts/play_fixture.lua", "--db", str(db_path)],
                            cwd=ROOT, input="/state\n/privacy\n/roomlog\n/quit\n", text=True,
                            capture_output=True, timeout=10, check=False)
    assert reopen.returncode == 0, reopen.stderr
    assert "Turn 5 | café" in reopen.stdout
    assert "PRIVACY PASS" in reopen.stdout
    assert "Room turn 5 | You: PUBLIC_ROOM_REPLAY_CHECK | Café: mina is listening in the café." in reopen.stdout
    with sqlite3.connect(db_path) as db:
        events = db.execute("SELECT kind, turn, character, text, fact_value FROM events ORDER BY seq").fetchall()
        outbox = db.execute("SELECT channel, recipient, text FROM outbox ORDER BY seq").fetchall()
        integrity = db.execute("PRAGMA integrity_check").fetchone()[0]
    assert sum(kind == "speech" for kind, _turn, _character, _text, _fact in events) == 4
    assert integrity == "ok", integrity
    speeches = [(character, text) for kind, _turn, character, text, _fact in events if kind == "speech"]
    assert speeches == [
        ("mina", "The rain makes this café feel cozy."),
        ("ren", "At least the espresso is still trying."),
        ("mina", "I am listening. Tell me a little more."),
        ("ren", "I would like to hear more about that."),
    ], speeches
    private_facts = {(character, fact) for kind, _turn, character, _text, fact in events if kind == "knowledge"}
    assert ("mina", "MINA_PRIVATE_HTTP_MARKER") in private_facts
    assert ("ren", "REN_PRIVATE_HTTP_MARKER") in private_facts
    room_rows = [row for row in outbox if row[0] == "room"]
    assert room_rows == [("room", "room", "mina is listening in the café.")], room_rows
    dm_rows = [row for row in outbox if row[0] == "dm"]
    assert dm_rows == [("dm", "player", text) for _character, text in speeches], dm_rows
    assert len(outbox) == 5
    public_texts = [text for _channel, _recipient, text in outbox] + [text for _character, text in speeches]
    assert all("MINA_PRIVATE_HTTP_MARKER" not in value
               and "REN_PRIVATE_HTTP_MARKER" not in value
               and "MINA_CURRENT_HTTP_DM_MARKER" not in value
               and "REN_CURRENT_HTTP_DM_MARKER" not in value
               and "SYNTHETIC_HTTP_FAILURE_TRIGGER" not in value
               and "SYNTHETIC_HTTP_TIMEOUT_TRIGGER" not in value
               and "SYNTHETIC_RAW_HTTP_DIAGNOSTIC_DO_NOT_PERSIST" not in value
               for value in public_texts)
    assert not any("SYNTHETIC_RAW_HTTP_DIAGNOSTIC_DO_NOT_PERSIST" in str(row)
                   for row in events + outbox)
    print("PASS: Lua CLI → DCBM adapter → loopback bridge → HTTP fixture; serial roles, provider fallbacks, private room egress, SQLite replay")
finally:
    server.shutdown()
    server.server_close()
    server_thread.join(timeout=2)
    if db_path:
        for suffix in ("", "-wal", "-shm"):
            try:
                Path(str(db_path) + suffix).unlink()
            except FileNotFoundError:
                pass

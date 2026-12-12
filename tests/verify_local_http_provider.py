"""Exercises DCBM's llama.cpp HTTP boundary with loopback-only synthetic service."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import sys
import threading
import time

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from typed.local_http_provider import LocalHTTPProvider


seen = []


class Handler(BaseHTTPRequestHandler):
    def do_POST(self):
        assert self.path == "/completion"
        assert self.headers.get("Authorization") == "Bearer fixture-only-token"
        assert self.headers.get("Content-Type") == "application/json"
        size = int(self.headers["Content-Length"])
        body = json.loads(self.rfile.read(size))
        seen.append(body)
        if body["prompt"] == "SYNTHETIC_TIMEOUT":
            self.close_connection = True
            time.sleep(0.35)
            return
        elif body["prompt"] == "SYNTHETIC_HTTP_ERROR":
            self.send_response(500)
            self.end_headers()
            self.wfile.write(b"SYNTHETIC_RAW_HTTP_DIAGNOSTIC")
            return
        result = {"content": "The café is warm and quiet."}
        raw = json.dumps(result).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(raw)))
        self.end_headers()
        self.wfile.write(raw)

    def log_message(self, *_args):
        pass


server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
thread = threading.Thread(target=server.serve_forever, daemon=True)
thread.start()
try:
    host, port = server.server_address
    for unsafe in (f"http://127.0.0.1.evil:{port}", f"http://user@127.0.0.1:{port}",
                   f"https://127.0.0.1:{port}"):
        try:
            LocalHTTPProvider(unsafe, "fixture-only-token")
            raise AssertionError("non-loopback provider address accepted")
        except ValueError:
            pass
    provider = LocalHTTPProvider(f"http://{host}:{port}", "fixture-only-token", 0.15)
    result = provider.generate({"capability": "mind", "input": "ROLE: Scene\nPUBLIC: café"})
    assert result.status == "success" and result.text == "The café is warm and quiet."
    assert seen[-1] == {"prompt": "ROLE: Scene\nPUBLIC: café", "stream": False,
                        "temperature": 0, "n_predict": 32, "stop": ["\n"],
                        "cache_prompt": False}

    start = time.monotonic()
    timeout = provider.generate({"capability": "mind", "input": "SYNTHETIC_TIMEOUT"})
    elapsed = time.monotonic() - start
    assert timeout.status == "timeout" and timeout.failure_code == "deadline_exceeded"
    assert elapsed < 0.5
    time.sleep(0.25)

    error = provider.generate({"capability": "mind", "input": "SYNTHETIC_HTTP_ERROR"})
    assert error.status == "error" and error.failure_code == "provider_error"
    assert "SYNTHETIC_RAW_HTTP_DIAGNOSTIC" not in repr(error)
    invalid = provider.generate({"capability": "mind", "input": "x", "private": "unexpected"})
    assert invalid.status == "error" and invalid.failure_code == "invalid_request"
    assert not any("private" in call for call in seen)
finally:
    server.shutdown()
    server.server_close()
    thread.join(timeout=1)
print("PASS: loopback /completion request shape, bearer auth, deadline and diagnostic containment")

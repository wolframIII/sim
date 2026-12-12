"""Bounded adapter for the DCBM llama.cpp /completion service contract.

JSON is used only at this external HTTP boundary. Prompts are already projected
by typed.dcbm_model_adapter; provider diagnostics are intentionally discarded.
"""
from dataclasses import dataclass
import json
from urllib.parse import urlsplit
import urllib.error
import urllib.request
import socket


@dataclass(frozen=True)
class ProviderResult:
    status: str
    text: str | None = None
    failure_code: str | None = None


class LocalHTTPProvider:
    def __init__(self, base_url: str, bearer_token: str, timeout_seconds: float = 8.0):
        parsed = urlsplit(base_url)
        if (parsed.scheme != "http" or parsed.hostname != "127.0.0.1"
                or parsed.port is None or parsed.path not in ("", "/")
                or parsed.username is not None or parsed.password is not None
                or parsed.query or parsed.fragment):
            raise ValueError("provider must use loopback HTTP")
        if not bearer_token or "\r" in bearer_token or "\n" in bearer_token:
            raise ValueError("invalid bearer token")
        if not 0.1 <= timeout_seconds <= 10.0:
            raise ValueError("timeout must be between 0.1 and 10 seconds")
        self.url = base_url.rstrip("/") + "/completion"
        self.bearer_token = bearer_token
        self.timeout_seconds = timeout_seconds

    def generate(self, request: dict) -> ProviderResult:
        if (not isinstance(request, dict) or set(request) != {"capability", "input"}
                or request["capability"] != "mind" or not isinstance(request["input"], str)
                or not request["input"] or len(request["input"]) > 4096):
            return ProviderResult("error", failure_code="invalid_request")
        payload = json.dumps({"prompt": request["input"], "n_predict": 128},
                             separators=(",", ":")).encode("utf-8")
        http_request = urllib.request.Request(
            self.url, data=payload, method="POST",
            headers={"Authorization": "Bearer " + self.bearer_token,
                     "Content-Type": "application/json"})
        try:
            with urllib.request.urlopen(http_request, timeout=self.timeout_seconds) as response:
                raw = response.read(64 * 1024 + 1)
            if len(raw) > 64 * 1024:
                return ProviderResult("error", failure_code="response_too_large")
            decoded = json.loads(raw)
            # llama.cpp's /completion response exposes generated text in "content".
            content = decoded.get("content") if isinstance(decoded, dict) else None
            if not isinstance(content, str):
                return ProviderResult("error", failure_code="invalid_response")
            return ProviderResult("success", text=content)
        except urllib.error.HTTPError:
            # HTTPError carries the response body and headers; discard both.
            return ProviderResult("error", failure_code="provider_error")
        except urllib.error.URLError as error:
            if isinstance(error.reason, (TimeoutError, socket.timeout)):
                return ProviderResult("timeout", failure_code="deadline_exceeded")
            return ProviderResult("error", failure_code="provider_unavailable")
        except (TimeoutError, socket.timeout):
            return ProviderResult("timeout", failure_code="deadline_exceeded")
        except (OSError, ValueError, json.JSONDecodeError):
            return ProviderResult("error", failure_code="provider_error")

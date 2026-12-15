"""Lightweight Managed AI Proxy for Smart Excel Scan.

Keeps GEMINI_API_KEY on the server so mobile users get zero-config Cloud AI
Vision OCR and Sheet AI Copilot prompts with per-IP daily rate limiting.
"""

from __future__ import annotations

import json
import os
import threading
import time
import urllib.error
import urllib.request
from collections import defaultdict
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

GEMINI_API_KEY = os.environ.get("GEMINI_API_KEY", "").strip()
GEMINI_MODEL = os.environ.get("GEMINI_MODEL", "gemini-2.5-flash").strip()
DAILY_LIMIT = int(os.environ.get("FREE_DAILY_LIMIT", "10"))
PORT = int(os.environ.get("PORT", "8080"))
MAX_BODY_BYTES = int(os.environ.get("MAX_BODY_BYTES", str(10 * 1024 * 1024)))

_usage_lock = threading.Lock()
_usage: dict[tuple[str, str], int] = defaultdict(int)


def _today() -> str:
    return time.strftime("%Y-%m-%d", time.gmtime())


def _extract_client_ip(headers, fallback_ip: str) -> str:
    forwarded = (headers.get("X-Forwarded-For") or "").strip()
    if forwarded:
        first = forwarded.split(",")[0].strip()
        if first:
            return first
    real_ip = (headers.get("X-Real-IP") or "").strip()
    if real_ip:
        return real_ip
    return fallback_ip


def _check_and_reserve_quota(client_ip: str) -> bool:
    today = _today()
    with _usage_lock:
        # Prune stale date keys so long-running processes stay bounded.
        stale = [k for k in _usage if k[1] != today]
        for k in stale:
            del _usage[k]
        key = (client_ip, today)
        if _usage[key] >= DAILY_LIMIT:
            return False
        _usage[key] += 1
        return True


def _release_quota(client_ip: str) -> None:
    today = _today()
    with _usage_lock:
        key = (client_ip, today)
        if _usage.get(key, 0) > 0:
            _usage[key] -= 1


def _call_gemini(parts: list[dict], api_key: str, model: str) -> tuple[int, str]:
    endpoint = (
        f"https://generativelanguage.googleapis.com/v1beta/models/{model}:generateContent"
    )
    gemini_req = urllib.request.Request(
        endpoint,
        data=json.dumps({
            "contents": [{"parts": parts}],
            "generationConfig": {
                "temperature": 0.1,
                "responseMimeType": "application/json",
            },
        }).encode("utf-8"),
        headers={
            "Content-Type": "application/json",
            "x-goog-api-key": api_key,
        },
        method="POST",
    )
    with urllib.request.urlopen(gemini_req, timeout=30) as resp:
        data = json.loads(resp.read().decode("utf-8"))
    candidates = data.get("candidates") or []
    if not candidates:
        raise ValueError("Upstream AI returned no candidates")
    res_parts = (candidates[0].get("content") or {}).get("parts") or []
    text = (res_parts[0].get("text") if res_parts else "") or ""
    if not text.strip():
        raise ValueError("Upstream AI returned empty content")
    return 200, text


class ProxyHandler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, format: str, *args) -> None:
        return

    def _send_cors_headers(self) -> None:
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
        self.send_header("Access-Control-Allow-Headers", "Content-Type, Authorization")

    def _send_raw_json(self, code: int, encoded: bytes) -> None:
        self.send_response(code)
        self._send_cors_headers()
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(encoded)))
        self.end_headers()
        self.wfile.write(encoded)

    def _send_json(self, code: int, payload: dict) -> None:
        self._send_raw_json(code, json.dumps(payload).encode("utf-8"))

    def _read_json_body(self) -> dict | None:
        raw_len = (self.headers.get("Content-Length") or "0").strip()
        try:
            length = int(raw_len)
        except ValueError:
            self._send_json(400, {"error": "Invalid Content-Length header"})
            return None
        if length <= 0:
            self._send_json(400, {"error": "Request body is required"})
            return None
        if length > MAX_BODY_BYTES:
            self._send_json(413, {"error": "Request body too large"})
            return None
        raw = self.rfile.read(length)
        try:
            parsed = json.loads(raw.decode("utf-8"))
        except (UnicodeDecodeError, json.JSONDecodeError):
            self._send_json(400, {"error": "Invalid JSON body"})
            return None
        if not isinstance(parsed, dict):
            self._send_json(400, {"error": "JSON object expected"})
            return None
        return parsed

    def do_OPTIONS(self) -> None:
        self.send_response(204)
        self._send_cors_headers()
        self.send_header("Content-Length", "0")
        self.end_headers()

    def do_GET(self) -> None:
        path = self.path.split("?", 1)[0]
        if path == "/health":
            self._send_json(
                200,
                {
                    "ok": True,
                    "configured": bool(GEMINI_API_KEY),
                    "dailyLimit": DAILY_LIMIT,
                },
            )
            return
        self._send_json(404, {"error": "Not found"})

    def do_POST(self) -> None:
        path = self.path.split("?", 1)[0]
        if path not in ("/v1/vision-ocr", "/v1/text-prompt"):
            self._send_json(404, {"error": "Not found"})
            return
        if not GEMINI_API_KEY:
            self._send_json(503, {"error": "GEMINI_API_KEY not configured on server"})
            return

        body = self._read_json_body()
        if body is None:
            return

        prompt = str(
            body.get("prompt") or "Extract table to JSON {headers, rows}"
        ).strip()
        if not prompt:
            self._send_json(400, {"error": "prompt is required"})
            return

        if path == "/v1/vision-ocr":
            image_b64 = str(body.get("imageBase64") or "").strip()
            if not image_b64:
                self._send_json(400, {"error": "imageBase64 is required"})
                return
            parts = [
                {"text": prompt},
                {"inline_data": {"mime_type": "image/jpeg", "data": image_b64}},
            ]
        else:
            parts = [{"text": prompt}]

        client_ip = _extract_client_ip(self.headers, self.client_address[0])
        if not _check_and_reserve_quota(client_ip):
            self._send_json(429, {"error": "Daily free Cloud AI limit reached"})
            return

        try:
            code, text = _call_gemini(parts, GEMINI_API_KEY, GEMINI_MODEL)
            self._send_raw_json(code, text.encode("utf-8"))
        except urllib.error.HTTPError as err:
            _release_quota(client_ip)
            self._send_json(err.code, {"error": f"Upstream AI error {err.code}"})
        except (urllib.error.URLError, TimeoutError, OSError) as err:
            _release_quota(client_ip)
            self._send_json(502, {"error": f"Upstream network error: {err}"})
        except ValueError as err:
            _release_quota(client_ip)
            self._send_json(502, {"error": str(err)})


if __name__ == "__main__":
    print(f"Smart Excel AI Proxy listening on :{PORT}")
    ThreadingHTTPServer(("0.0.0.0", PORT), ProxyHandler).serve_forever()

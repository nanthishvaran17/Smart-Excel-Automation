"""Lightweight Managed AI Proxy for Smart Excel Scan.

Keeps GEMINI_API_KEY / OPENAI_API_KEY on the server so mobile users get
zero-config Cloud AI Vision OCR with per-IP daily rate limiting.
"""

from __future__ import annotations

import json
import os
import time
import urllib.request
import urllib.error
from collections import defaultdict
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

GEMINI_API_KEY = os.environ.get("GEMINI_API_KEY", "").strip()
DAILY_LIMIT = int(os.environ.get("FREE_DAILY_LIMIT", "10"))
PORT = int(os.environ.get("PORT", "8080"))

_usage: dict[tuple[str, str], int] = defaultdict(int)


def _today() -> str:
    return time.strftime("%Y-%m-%d", time.gmtime())


class ProxyHandler(BaseHTTPRequestHandler):
    def _send_json(self, code: int, payload: dict) -> None:
        raw = json.dumps(payload).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(raw)))
        self.end_headers()
        self.wfile.write(raw)

    def do_GET(self) -> None:
        if self.path == "/health":
            self._send_json(200, {"ok": True, "configured": bool(GEMINI_API_KEY)})
            return
        self._send_json(404, {"error": "Not found"})

    def do_POST(self) -> None:
        if self.path != "/v1/vision-ocr":
            self._send_json(404, {"error": "Not found"})
            return
        if not GEMINI_API_KEY:
            self._send_json(503, {"error": "GEMINI_API_KEY not configured on server"})
            return

        client_ip = self.client_address[0]
        key = (client_ip, _today())
        if _usage[key] >= DAILY_LIMIT:
            self._send_json(429, {"error": "Daily free Cloud AI limit reached"})
            return

        length = int(self.headers.get("Content-Length", "0"))
        body = json.loads(self.rfile.read(length).decode("utf-8"))
        image_b64 = body.get("imageBase64", "")
        prompt = body.get("prompt", "Extract table to JSON {headers, rows}")
        if not image_b64:
            self._send_json(400, {"error": "imageBase64 is required"})
            return

        gemini_req = urllib.request.Request(
            "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent",
            data=json.dumps({
                "contents": [{
                    "parts": [
                        {"text": prompt},
                        {"inline_data": {"mime_type": "image/jpeg", "data": image_b64}},
                    ]
                }],
                "generationConfig": {
                    "temperature": 0.1,
                    "responseMimeType": "application/json",
                },
            }).encode("utf-8"),
            headers={
                "Content-Type": "application/json",
                "x-goog-api-key": GEMINI_API_KEY,
            },
            method="POST",
        )
        try:
            with urllib.request.urlopen(gemini_req, timeout=30) as resp:
                data = json.loads(resp.read().decode("utf-8"))
            _usage[key] += 1
            text = (
                data.get("candidates", [{}])[0]
                .get("content", {})
                .get("parts", [{}])[0]
                .get("text", "{}")
            )
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            encoded = text.encode("utf-8")
            self.send_header("Content-Length", str(len(encoded)))
            self.end_headers()
            self.wfile.write(encoded)
        except urllib.error.HTTPError as err:
            self._send_json(err.code, {"error": f"Upstream AI error {err.code}"})


if __name__ == "__main__":
    print(f"Smart Excel AI Proxy listening on :{PORT}")
    ThreadingHTTPServer(("0.0.0.0", PORT), ProxyHandler).serve_forever()

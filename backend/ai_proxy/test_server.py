import json
import threading
import unittest
import urllib.error
import urllib.request
from http.server import ThreadingHTTPServer
from unittest.mock import patch

import server


class AiProxyServerTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        server.GEMINI_API_KEY = "test-gemini-key"
        server.DAILY_LIMIT = 2
        server._usage.clear()
        cls.httpd = ThreadingHTTPServer(("127.0.0.1", 0), server.ProxyHandler)
        cls.port = cls.httpd.server_address[1]
        cls.thread = threading.Thread(target=cls.httpd.serve_forever, daemon=True)
        cls.thread.start()

    @classmethod
    def tearDownClass(cls):
        cls.httpd.shutdown()
        cls.httpd.server_close()

    def _request(self, method: str, path: str, payload: dict | str | None = None, headers: dict | None = None):
        req_headers = dict(headers or {})
        data = None
        if isinstance(payload, dict):
            data = json.dumps(payload).encode("utf-8")
            req_headers.setdefault("Content-Type", "application/json")
        elif isinstance(payload, str):
            data = payload.encode("utf-8")
        req = urllib.request.Request(
            f"http://127.0.0.1:{self.port}{path}",
            data=data,
            headers=req_headers,
            method=method,
        )
        try:
            with urllib.request.urlopen(req, timeout=5) as resp:
                return resp.status, json.loads(resp.read().decode("utf-8"))
        except urllib.error.HTTPError as err:
            return err.code, json.loads(err.read().decode("utf-8"))

    def test_health_endpoint(self):
        code, body = self._request("GET", "/health")
        self.assertEqual(code, 200)
        self.assertTrue(body["ok"])
        self.assertTrue(body["configured"])

    def test_rejects_bad_json_and_missing_fields(self):
        code, body = self._request("POST", "/v1/vision-ocr", payload="{not-json")
        self.assertEqual(code, 400)
        self.assertIn("Invalid JSON", body["error"])

        code2, body2 = self._request("POST", "/v1/vision-ocr", payload={"prompt": "hi"})
        self.assertEqual(code2, 400)
        self.assertIn("imageBase64", body2["error"])

    def test_vision_and_text_prompt_with_xff_rate_limit(self):
        server._usage.clear()
        with patch.object(server, "_call_gemini", return_value=(200, '{"headers":["Item"],"rows":[["Book"]]}')):
            c1, b1 = self._request(
                "POST",
                "/v1/vision-ocr",
                payload={"imageBase64": "AAAA", "prompt": "extract"},
                headers={"X-Forwarded-For": "203.0.113.10"},
            )
            c2, _ = self._request(
                "POST",
                "/v1/text-prompt",
                payload={"prompt": "summarize"},
                headers={"X-Forwarded-For": "203.0.113.10"},
            )
            c3, b3 = self._request(
                "POST",
                "/v1/vision-ocr",
                payload={"imageBase64": "AAAA"},
                headers={"X-Forwarded-For": "203.0.113.10"},
            )
            c_other_ip, _ = self._request(
                "POST",
                "/v1/text-prompt",
                payload={"prompt": "other user"},
                headers={"X-Forwarded-For": "203.0.113.20"},
            )
        self.assertEqual(c1, 200)
        self.assertEqual(b1["rows"], [["Book"]])
        self.assertEqual(c2, 200)
        self.assertEqual(c3, 429)
        self.assertIn("limit", b3["error"].lower())
        self.assertEqual(c_other_ip, 200)


if __name__ == "__main__":
    unittest.main()

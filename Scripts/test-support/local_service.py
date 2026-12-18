"""Loopback-only protocol fixture for the macOS integration test."""

import sys
from http.server import BaseHTTPRequestHandler, HTTPServer
import json


class Fixture(BaseHTTPRequestHandler):
    def log_message(self, fmt, *args):
        return

    def reply(self, value, status=200):
        payload = json.dumps(value).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(payload)))
        self.end_headers()
        self.wfile.write(payload)

    def do_GET(self):
        if self.headers.get("Authorization"):
            return self.reply({}, 403)
        if self.path == "/api/tags":
            return self.reply({"models": [{"model": "qwen3:0.6b"}]})
        if self.path == "/v1/models":
            return self.reply({"data": [{"id": "local-chat"}, {"id": "test-embedding"}, {"id": "local-chat"}]})
        if self.path == "/audio/models":
            return self.reply({"data": [{"id": "voice-test"}]})
        if self.path == "/limited/models":
            return self.reply({}, 429)
        if self.path == "/redirect/models":
            self.send_response(307)
            self.send_header("Location", "/v1/models")
            self.end_headers()
            return
        self.reply({}, 404)

    def do_POST(self):
        size = int(self.headers.get("Content-Length", "0"))
        if self.headers.get("Authorization") or not 0 < size < 65536:
            return self.reply({}, 400)
        raw = self.rfile.read(size)
        if self.path == "/audio/audio/transcriptions":
            if not self.headers.get("Content-Type", "").startswith("multipart/form-data; boundary="):
                return self.reply({}, 400)
            if not all(key in raw for key in [b"voice-test", b"RIFF", b"WAVE", b"voice.wav", b'name="language"']):
                return self.reply({}, 400)
            return self.reply({"text": "打开计算器"})
        data = json.loads(raw)
        messages = data.get("input") or data.get("messages", [])
        if not messages or messages[-1]["role"] != "user" or data.get("stream") is not False:
            return self.reply({}, 400)
        verdict = json.dumps({"command": messages[-1]["content"] == "打开计算器", "confidence": 0.91})
        if self.path == "/api/chat" and data.get("model") == "qwen3:0.6b" and data.get("think") is False:
            return self.reply({"done": True, "message": {"content": verdict}})
        if data.get("model") == "local-chat":
            if self.path == "/v1/chat/completions":
                return self.reply({"choices": [{"message": {"content": verdict}, "finish_reason": "stop"}]})
            if self.path == "/v1/responses" and data.get("store") is False:
                message = {"type": "message", "role": "assistant", "content": [{"type": "output_text", "text": verdict}]}
                return self.reply({"status": "completed", "output": [message]})
        self.reply({}, 400)


if __name__ == "__main__":
    with HTTPServer(("127.0.0.1", 0), Fixture) as server:
        server.timeout = 10
        print(server.server_port, flush=True)
        server.handle_timeout = lambda: sys.exit(0)
        for _ in range(40):
            server.handle_request()

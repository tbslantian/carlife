#!/usr/bin/env python3
"""Offline tests using an actual local HTTP server; no iPad is required."""
from __future__ import annotations

from contextlib import contextmanager, redirect_stderr, redirect_stdout
import getpass
from http.server import BaseHTTPRequestHandler, HTTPServer
import io
import json
import os
from pathlib import Path
import socket
import sys
import tempfile
import threading
import unittest
from unittest.mock import Mock, patch
import warnings

sys.path.insert(0, str(Path(__file__).resolve().parent))
import ipad_debug as debug


TOKEN = "sample-private-session-token"


@contextmanager
def local_server(responder):
    requests = []

    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            requests.append((self.command, self.path, dict(self.headers)))
            status, body, headers = responder(self.path, self.headers)
            self.send_response(status)
            self.send_header("Content-Type", "application/json")
            for key, value in headers.items():
                self.send_header(key, value)
            self.end_headers()
            self.wfile.write(body)

        def log_message(self, *args):
            pass

    server = HTTPServer(("127.0.0.1", 0), Handler)
    worker = threading.Thread(target=server.serve_forever, kwargs={"poll_interval": 0.01}, daemon=True)
    worker.start()
    try:
        yield debug.DebugClient("127.0.0.1", TOKEN, server.server_port), requests, server.server_port
    finally:
        server.shutdown()
        server.server_close()
        worker.join(timeout=2)


def json_response(value):
    data = json.dumps(value).encode("utf-8")
    return 200, data, {"Content-Length": str(len(data))}


def logs(*sequences, latest=None, oldest=None, session="first", truncated=False):
    return {
        "logs": [{"sequence": item, "text": f"line {item}", "timestamp": "2026-12-10T01:02:03Z"}
                 for item in sequences],
        "latestSequence": latest if latest is not None else max(sequences, default=0),
        "oldestSequence": oldest if oldest is not None else min(sequences, default=0),
        "sessionID": session,
        "truncated": truncated,
    }


class AddressAndTokenTests(unittest.TestCase):
    def test_literal_unicast_addresses(self):
        for value in ("192.168.43.10", "10.217.218.73", "127.0.0.1", "169.254.20.1"):
            self.assertEqual(debug.valid_host(value), value)
        for value in ("localhost", "http://192.168.1.2", "1.2.3", "01.2.3.4", "::1",
                      "0.2.3.4", "224.0.0.1", "240.1.2.3", "255.255.255.255", "1.2.3.4 "):
            with self.subTest(value=value), self.assertRaises(Exception):
                debug.valid_host(value)

    def test_port_validation(self):
        for value in ("1", "7979", "65535"):
            self.assertEqual(debug.valid_port(value), int(value))
        for value in ("0", "65536", "hello", "1.5"):
            with self.subTest(value=value), self.assertRaises(Exception):
                debug.valid_port(value)

    def test_token_environment_precedes_prompt(self):
        with patch.dict(os.environ, {"CARLIFEPAD_DEBUG_TOKEN": TOKEN}), patch.object(getpass, "getpass") as prompt:
            self.assertEqual(debug.read_token(), TOKEN)
            prompt.assert_not_called()

    def test_hidden_prompt(self):
        with patch.dict(os.environ, {}, clear=True), patch.object(getpass, "getpass", return_value=TOKEN) as prompt:
            self.assertEqual(debug.read_token(), TOKEN)
            prompt.assert_called_once()

    def test_refuses_visible_getpass_fallback(self):
        def warn(*args):
            warnings.warn("cannot hide input", getpass.GetPassWarning)
        with patch.dict(os.environ, {}, clear=True), patch.object(getpass, "getpass", side_effect=warn):
            with self.assertRaisesRegex(debug.DebugError, "无法隐藏"):
                debug.read_token()

    def test_empty_or_header_injection_token_rejected(self):
        for token in ("", "a b", "abc\r\nAuthorization: injected", "秘密"):
            with self.subTest(token=repr(token)), patch.dict(os.environ, {"CARLIFEPAD_DEBUG_TOKEN": token}):
                with self.assertRaises(debug.DebugError):
                    debug.read_token()
                with self.assertRaises(debug.DebugError):
                    debug.DebugClient("127.0.0.1", token)

    def test_no_command_line_token_argument(self):
        with redirect_stderr(io.StringIO()), self.assertRaises(SystemExit):
            debug.build_parser().parse_args(["--host", "127.0.0.1", "--token", TOKEN])


class HTTPTests(unittest.TestCase):
    def test_direct_request_has_bearer_and_ignores_proxies(self):
        with local_server(lambda path, headers: json_response({"state": "ready"})) as (client, requests, _):
            with patch.dict(os.environ, {"http_proxy": "http://127.0.0.1:1", "HTTP_PROXY": "http://127.0.0.1:1",
                                         "ALL_PROXY": "http://127.0.0.1:1", "NO_PROXY": "", "no_proxy": ""}):
                self.assertEqual(client.status(), {"state": "ready"})
            self.assertEqual(requests[0][0:2], ("GET", "/api/status"))
            self.assertEqual(requests[0][2]["Authorization"], "Bearer " + TOKEN)

    def test_log_cursor_and_schema(self):
        with local_server(lambda path, headers: json_response(logs(42, latest=42, oldest=30))) as (client, requests, _):
            self.assertEqual(client.logs(41)["logs"][0]["sequence"], 42)
            self.assertEqual(requests[0][1], "/api/logs?after=41")
            with self.assertRaises(debug.DebugError):
                client.logs(True)
            with self.assertRaises(debug.DebugError):
                client.logs(-1)

    def test_status_and_logs_redact_token_and_secret_fields(self):
        value = logs(1)
        value["logs"][0]["text"] = "Authorization: Bearer " + TOKEN
        value["token"] = "another-secret"
        value[TOKEN] = {"password": "secret", "nested": [TOKEN]}
        with local_server(lambda path, headers: json_response(value)) as (client, _, _):
            for result in (client.status(), client.logs()):
                serialized = json.dumps(result, ensure_ascii=False)
                self.assertNotIn(TOKEN, serialized)
                self.assertNotIn("another-secret", serialized)
                self.assertEqual(result["token"], debug.REDACTED)

    def test_auth_error_does_not_echo_response(self):
        with local_server(lambda path, headers: (401, TOKEN.encode(), {})) as (client, _, _):
            with self.assertRaisesRegex(debug.DebugError, "HTTP 401") as caught:
                client.status()
            self.assertNotIn(TOKEN, str(caught.exception))

    def test_other_http_error(self):
        with local_server(lambda path, headers: (503, TOKEN.encode(), {})) as (client, _, _):
            with self.assertRaisesRegex(debug.DebugError, "HTTP 503") as caught:
                client.status()
            self.assertNotIn(TOKEN, str(caught.exception))

    def test_declared_size_limit(self):
        with local_server(lambda path, headers: (200, b"{}", {"Content-Length": str(debug.MAX_RESPONSE_BYTES + 1)})) as (client, _, _):
            with self.assertRaisesRegex(debug.DebugError, "1 MiB"):
                client.status()

    def test_unannounced_size_limit(self):
        with local_server(lambda path, headers: (200, b" " * (debug.MAX_RESPONSE_BYTES + 1), {})) as (client, _, _):
            with self.assertRaisesRegex(debug.DebugError, "1 MiB"):
                client.status()

    def test_malformed_or_non_object_json(self):
        for body in (b"not json", b"\xff", b"[]", b'{"x":NaN}', b'{"x":1,"x":2}'):
            with self.subTest(body=body), local_server(lambda path, headers: (200, body, {})) as (client, _, _):
                with self.assertRaises(debug.DebugError):
                    client.status()

    def test_invalid_log_schemas(self):
        cases = [[], {"logs": []}, {"logs": [], "latestSequence": True},
                 {**logs(1), "oldestSequence": 2}, {**logs(1), "sessionID": 4},
                 {**logs(1), "truncated": 1}, logs(2, 1), logs(1, 1),
                 {**logs(1), "logs": [{"sequence": 1, "text": 2, "timestamp": "now"}]}]
        for value in cases:
            with self.subTest(value=value), local_server(lambda path, headers: json_response(value)) as (client, _, _):
                with self.assertRaises(debug.DebugError):
                    client.logs()

    def test_timeout_and_refused_errors_do_not_echo_internal_error(self):
        for problem, text in ((socket.timeout(TOKEN), "连接超时"),
                              (ConnectionRefusedError(111, TOKEN), "连接被拒绝")):
            connection = Mock()
            connection.getresponse.side_effect = problem
            with patch.object(debug.http.client, "HTTPConnection", return_value=connection) as constructor:
                with self.assertRaisesRegex(debug.DebugError, text) as caught:
                    debug.DebugClient("127.0.0.1", TOKEN).status()
                constructor.assert_called_once_with("127.0.0.1", 7979, timeout=3.0)
                connection.close.assert_called_once()
                self.assertNotIn(TOKEN, str(caught.exception))

    def test_truncated_body(self):
        with local_server(lambda path, headers: (200, b"{}", {"Content-Length": "20"})) as (client, _, _):
            with self.assertRaises(debug.DebugError):
                client.status()


class TrackingAndCLITests(unittest.TestCase):
    def test_poll_sends_cursor_and_deduplicates(self):
        responses = iter((logs(1, 2), logs(2, 3, oldest=1)))
        with local_server(lambda path, headers: json_response(next(responses))) as (client, requests, _):
            tracker = debug.LogTracker()
            self.assertEqual(len(tracker.poll(client)[0]), 2)
            self.assertEqual([item["sequence"] for item in tracker.poll(client)[0]], [3])
            self.assertEqual([request[1] for request in requests], ["/api/logs?after=0", "/api/logs?after=2"])
            self.assertEqual(tracker.cursor, 3)

    def test_session_change_resets_even_if_new_counter_is_larger(self):
        client = Mock()
        client.logs.side_effect = [logs(1), logs(latest=8, oldest=1, session="second"),
                                   logs(1, 2, 3, 4, 5, 6, 7, 8, session="second")]
        tracker = debug.LogTracker()
        tracker.poll(client)
        fresh, notices = tracker.poll(client)
        self.assertEqual(len(fresh), 8)
        self.assertTrue(any("重置" in item for item in notices))
        self.assertEqual([call.args for call in client.logs.call_args_list], [(0,), (1,), (0,)])
        self.assertEqual(tracker.entries[0]["sessionID"], "first")
        self.assertEqual(tracker.entries[-1]["sessionID"], "second")

    def test_counter_decrease_resets_without_session_id(self):
        first, empty, reset = logs(10), logs(), logs(1)
        for item in (first, empty, reset):
            item.pop("sessionID")
        client = Mock()
        client.logs.side_effect = [first, empty, reset]
        tracker = debug.LogTracker()
        tracker.poll(client)
        fresh, notices = tracker.poll(client)
        self.assertEqual(fresh[0]["sequence"], 1)
        self.assertTrue(any("重置" in item for item in notices))

    def test_ring_gap_and_bounded_report(self):
        client = Mock()
        client.logs.return_value = logs(40, 41, 42, truncated=True)
        tracker = debug.LogTracker()
        with patch.object(debug, "MAX_RETAINED_LOGS", 2):
            _, notices = tracker.poll(client)
        self.assertTrue(any("覆盖" in item for item in notices))
        self.assertEqual(tracker.omitted_logs, 1)
        self.assertEqual([item["sequence"] for item in tracker.entries], [41, 42])

    def test_report_redacts_at_output_boundary(self):
        with tempfile.TemporaryDirectory() as directory:
            tracker = debug.LogTracker()
            tracker.entries = [{"text": TOKEN}]
            path = Path(directory) / "report.json"
            debug.write_report(path, "127.0.0.1", 7979, {"token": TOKEN, "deep": [TOKEN]}, tracker, TOKEN)
            body = path.read_text(encoding="utf-8")
            self.assertNotIn(TOKEN, body)
            self.assertEqual(json.loads(body)["logs"][0]["text"], debug.REDACTED)

    def test_default_only_reads_status(self):
        with local_server(lambda path, headers: json_response({"state": "ready"})) as (_, requests, port):
            out = io.StringIO()
            with patch.dict(os.environ, {"CARLIFEPAD_DEBUG_TOKEN": TOKEN}), redirect_stdout(out):
                self.assertEqual(debug.main(["--host", "127.0.0.1", "--port", str(port)]), 0)
            self.assertEqual([item[1] for item in requests], ["/api/status"])
            self.assertIn("ready", out.getvalue())
            self.assertNotIn(TOKEN, out.getvalue())

    def test_output_collects_logs_and_follow_stops_cleanly(self):
        def respond(path, headers):
            return json_response(logs(1) if path.startswith("/api/logs") else {"note": TOKEN})
        with tempfile.TemporaryDirectory() as directory, local_server(respond) as (_, requests, port):
            out = io.StringIO()
            path = Path(directory) / "report.json"
            with patch.dict(os.environ, {"CARLIFEPAD_DEBUG_TOKEN": TOKEN}), redirect_stdout(out), \
                    patch.object(debug.time, "sleep", side_effect=KeyboardInterrupt):
                code = debug.main(["--host", "127.0.0.1", "--port", str(port), "--follow", "--output", str(path)])
            self.assertEqual(code, 0)
            self.assertIn("已停止", out.getvalue())
            self.assertNotIn(TOKEN, out.getvalue())
            self.assertNotIn(TOKEN, path.read_text(encoding="utf-8"))
            self.assertEqual([item[1] for item in requests], ["/api/status", "/api/logs?after=0"])

    def test_http_error_returns_one_without_token_leak(self):
        with local_server(lambda path, headers: (401, TOKEN.encode(), {})) as (_, requests, port):
            error = io.StringIO()
            with patch.dict(os.environ, {"CARLIFEPAD_DEBUG_TOKEN": TOKEN}), redirect_stderr(error):
                code = debug.main(["--host", "127.0.0.1", "--port", str(port)])
            self.assertEqual(code, 1)
            self.assertIn("HTTP 401", error.getvalue())
            self.assertNotIn(TOKEN, error.getvalue())


if __name__ == "__main__":
    unittest.main(verbosity=2)

#!/usr/bin/env python3
"""Read-only LAN viewer for CarLifePad's manually enabled debug interface.

Examples:
    python Tools/ipad_debug.py --host 192.168.43.12
    python Tools/ipad_debug.py --host 192.168.43.12 --follow --output report.json

Paste the token displayed by the iPad into the hidden prompt, or set
CARLIFEPAD_DEBUG_TOKEN in this process's environment. Tokens are never accepted
as command-line arguments or included in reports. Only /api/status and
/api/logs are requested; proxy environment variables are deliberately ignored.
"""
from __future__ import annotations

import argparse
from datetime import datetime, timezone
import errno
import getpass
import http.client
import ipaddress
import json
import os
from pathlib import Path
import socket
import sys
import time
import warnings


DEFAULT_PORT = 7979
HTTP_TIMEOUT = 3.0
MAX_RESPONSE_BYTES = 1024 * 1024
MAX_RETAINED_LOGS = 5000
REDACTED = "<已隐藏>"


class DebugError(Exception):
    """A safe, user-facing diagnostic with no response bodies or credentials."""


def valid_host(value: str) -> str:
    try:
        address = ipaddress.IPv4Address(value)
    except ipaddress.AddressValueError as error:
        raise argparse.ArgumentTypeError("--host 必须是完整 IPv4 地址，不能是网址或主机名") from error
    if int(address) < 0x01000000 or int(address) >= 0xE0000000:
        raise argparse.ArgumentTypeError("--host 必须是单播 IPv4 地址")
    return str(address)


def valid_port(value: str) -> int:
    try:
        port = int(value)
    except ValueError as error:
        raise argparse.ArgumentTypeError("--port 必须是 1–65535 的整数") from error
    if not 1 <= port <= 65535:
        raise argparse.ArgumentTypeError("--port 必须是 1–65535 的整数")
    return port


def read_token() -> str:
    token = os.environ.get("CARLIFEPAD_DEBUG_TOKEN")
    if token is None:
        try:
            # getpass otherwise falls back to visibly echoing sensitive input.
            with warnings.catch_warnings():
                warnings.simplefilter("error", getpass.GetPassWarning)
                token = getpass.getpass("输入 iPad 显示的调试令牌（输入隐藏）：")
        except (getpass.GetPassWarning, EOFError, OSError) as error:
            raise DebugError("无法隐藏令牌输入；请在终端运行，或设置 CARLIFEPAD_DEBUG_TOKEN 环境变量") from error
    if not token or len(token) > 4096 or any(not 33 <= ord(char) <= 126 for char in token):
        raise DebugError("调试令牌为空或格式无效；请重新复制 iPad 本次开启调试后显示的令牌")
    return token


def redact(value: object, token: str) -> object:
    """Redact credential-shaped fields and exact token occurrences, even in keys."""
    if isinstance(value, str):
        return value.replace(token, REDACTED) if token else value
    if isinstance(value, list):
        return [redact(item, token) for item in value]
    if isinstance(value, dict):
        result = {}
        for key, item in value.items():
            safe_key = str(redact(str(key), token))
            normalized_key = str(key).casefold().replace("_", "").replace("-", "")
            if any(word in normalized_key for word in ("token", "authorization", "password", "secret")):
                result[safe_key] = REDACTED
            else:
                result[safe_key] = redact(item, token)
        return result
    return value


def _json_object(pairs: list[tuple[str, object]]) -> dict:
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError("duplicate JSON member")
        result[key] = value
    return result


def _invalid_constant(value: str) -> None:
    raise ValueError("non-finite JSON number")


def _counter(value: object) -> bool:
    return isinstance(value, int) and not isinstance(value, bool) and value >= 0


class DebugClient:
    def __init__(self, host: str, token: str, port: int = DEFAULT_PORT):
        # Recheck even when used as a library, to avoid accepting arbitrary URLs.
        try:
            self.host, self.port = valid_host(host), valid_port(str(port))
        except argparse.ArgumentTypeError as error:
            raise DebugError(str(error)) from error
        if not token or len(token) > 4096 or any(not 33 <= ord(char) <= 126 for char in token):
            raise DebugError("调试令牌格式无效")
        self._token = token

    def _get(self, path: str) -> dict:
        connection = http.client.HTTPConnection(self.host, self.port, timeout=HTTP_TIMEOUT)
        try:
            connection.request("GET", path, headers={
                "Authorization": "Bearer " + self._token,
                "Accept": "application/json",
                "Connection": "close",
            })
            response = connection.getresponse()
            if response.status == 401:
                raise DebugError("认证失败（HTTP 401）：请使用 iPad 当前显示的令牌；重新开启调试会更换令牌")
            if response.status != 200:
                raise DebugError(f"iPad 调试接口返回 HTTP {response.status}；请确认地址和端口对应 CarLifePad")
            declared = response.getheader("Content-Length")
            if declared is not None:
                try:
                    size = int(declared)
                except ValueError as error:
                    raise DebugError("调试接口响应的长度声明无效") from error
                if size < 0 or size > MAX_RESPONSE_BYTES:
                    raise DebugError("调试接口响应超过 1 MiB 上限，已停止读取")
            body = response.read(MAX_RESPONSE_BYTES + 1)
            if len(body) > MAX_RESPONSE_BYTES:
                raise DebugError("调试接口响应超过 1 MiB 上限，已停止读取")
            if declared is not None and len(body) != size:
                raise DebugError("调试接口响应不完整；请重试")
            try:
                value = json.loads(body.decode("utf-8"), object_pairs_hook=_json_object,
                                   parse_constant=_invalid_constant)
            except (UnicodeDecodeError, ValueError, RecursionError) as error:
                raise DebugError("调试接口返回了无效 JSON；请确认使用配套版本的 CarLifePad") from error
            if not isinstance(value, dict):
                raise DebugError("调试接口 JSON 格式不匹配：顶层必须是对象")
            return value
        except DebugError:
            raise
        except (TimeoutError, socket.timeout) as error:
            raise DebugError("连接超时（3 秒）：确认 Windows 与 iPad 处于同一局域网，且 iPad 应用保持前台") from error
        except http.client.HTTPException as error:
            raise DebugError("调试接口 HTTP 响应不完整或格式无效；请重试") from error
        except OSError as error:
            if (isinstance(error, ConnectionRefusedError) or error.errno == errno.ECONNREFUSED
                    or getattr(error, "winerror", None) == 10061):
                message = "连接被拒绝：请在 iPad 的 CarLifePad 中开启局域网调试，并核对 iPad IP 和端口"
            elif error.errno == errno.ETIMEDOUT or getattr(error, "winerror", None) == 10060:
                message = "连接超时（3 秒）：确认 Windows 与 iPad 处于同一局域网，且 iPad 应用保持前台"
            else:
                message = "网络连接失败：请核对 iPad IP、局域网连接和防火墙设置"
            raise DebugError(message) from error
        finally:
            connection.close()

    def status(self) -> dict:
        try:
            return redact(self._get("/api/status"), self._token)
        except RecursionError as error:
            raise DebugError("调试接口 JSON 嵌套过深，已停止处理") from error

    def logs(self, after: int = 0) -> dict:
        if not _counter(after):
            raise DebugError("日志游标必须是非负整数")
        value = self._get(f"/api/logs?after={after}")
        logs, latest = value.get("logs"), value.get("latestSequence")
        oldest = value.get("oldestSequence")
        if not isinstance(logs, list) or not _counter(latest):
            raise DebugError("日志 JSON 格式不匹配：缺少 logs 或 latestSequence")
        if oldest is not None and (not _counter(oldest) or oldest > latest):
            raise DebugError("日志 JSON 格式不匹配：oldestSequence 无效")
        if "truncated" in value and not isinstance(value["truncated"], bool):
            raise DebugError("日志 JSON 格式不匹配：truncated 无效")
        if "sessionID" in value and not isinstance(value["sessionID"], str):
            raise DebugError("日志 JSON 格式不匹配：sessionID 无效")
        previous = 0
        for entry in logs:
            if (not isinstance(entry, dict) or not _counter(entry.get("sequence"))
                    or entry["sequence"] <= previous or entry["sequence"] > latest
                    or not isinstance(entry.get("text"), str)
                    or not isinstance(entry.get("timestamp"), str)
                    or (oldest is not None and entry["sequence"] < oldest)):
                raise DebugError("日志 JSON 格式不匹配：日志条目或序号无效")
            previous = entry["sequence"]
        try:
            return redact(value, self._token)
        except RecursionError as error:
            raise DebugError("调试接口 JSON 嵌套过深，已停止处理") from error


class LogTracker:
    """Maintain a cursor within one server session and a bounded report history."""
    def __init__(self):
        self.cursor = 0
        self.session_id: str | None = None
        self.entries: list[dict] = []
        self.notices: list[str] = []
        self.omitted_logs = 0

    def poll(self, client: DebugClient) -> tuple[list[dict], list[str]]:
        batch = client.logs(self.cursor)
        messages = []
        session = batch.get("sessionID")
        restarted = (self.session_id is not None and session is not None
                     and session != self.session_id) or batch["latestSequence"] < self.cursor
        if restarted:
            messages.append("iPad 调试会话已重新开启，日志游标已重置。")
            self.cursor = 0
            batch = client.logs(0)
            session = batch.get("sessionID")
        if session is not None:
            self.session_id = session
        oldest = batch.get("oldestSequence")
        if batch.get("truncated") or (oldest is not None and oldest > self.cursor + 1):
            messages.append("iPad 日志缓冲区已覆盖部分旧记录；以下从当前保留的日志继续。")
        fresh = [entry for entry in batch["logs"] if entry["sequence"] > self.cursor]
        if fresh:
            self.cursor = fresh[-1]["sequence"]
        # Preserve session identity so reset sequence numbers are unambiguous.
        self.entries.extend({**entry, "sessionID": self.session_id} for entry in fresh)
        overflow = max(0, len(self.entries) - MAX_RETAINED_LOGS)
        if overflow:
            del self.entries[:overflow]
            self.omitted_logs += overflow
        self.notices.extend(messages)
        self.notices = self.notices[-100:]
        return fresh, messages


def write_report(path: Path, host: str, port: int, status: dict,
                 tracker: LogTracker, token: str) -> None:
    report = {
        "generatedAt": datetime.now(timezone.utc).isoformat(),
        "iPad": {"host": host, "port": port},
        "status": status,
        "logs": tracker.entries,
        "latestSequence": tracker.cursor,
        "sessionID": tracker.session_id,
        "notices": tracker.notices,
        "clientOmittedLogs": tracker.omitted_logs,
    }
    # Redact again at the final output boundary, including fields from callers.
    try:
        encoded = json.dumps(redact(report, token), ensure_ascii=False, indent=2) + "\n"
        path.write_text(encoded, encoding="utf-8")
    except (OSError, ValueError, RecursionError) as error:
        raise DebugError("无法写入调试报告；请检查输出路径和文件权限") from error


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description="只读查看 iPad CarLifePad 的局域网调试状态与日志")
    parser.add_argument("--host", required=True, type=valid_host, help="iPad 调试页显示的 IPv4 地址")
    parser.add_argument("--port", type=valid_port, default=DEFAULT_PORT, help="调试端口（默认 7979）")
    parser.add_argument("--follow", action="store_true", help="每秒读取新增日志，Ctrl+C 停止")
    parser.add_argument("--output", type=Path, help="保存 JSON 报告（不含令牌）；持续模式每 5 秒更新")
    return parser


def _print_logs(entries: list[dict], notices: list[str], token: str) -> None:
    for notice in notices:
        print(redact(notice, token), flush=True)
    for entry in entries:
        print(redact(f"[{entry['timestamp']}] #{entry['sequence']} {entry['text']}", token), flush=True)


def main(argv: list[str] | None = None) -> int:
    for stream in (sys.stdout, sys.stderr):
        if hasattr(stream, "reconfigure"):
            stream.reconfigure(encoding="utf-8")
    args = build_parser().parse_args(argv)
    token = ""
    tracker = LogTracker()
    status = None
    exit_code = 0
    try:
        token = read_token()
        client = DebugClient(args.host, token, args.port)
        status = client.status()
        print("iPad 状态：")
        print(json.dumps(status, ensure_ascii=False, indent=2), flush=True)
        if args.follow or args.output:
            entries, notices = tracker.poll(client)
            if args.follow:
                _print_logs(entries, notices, token)
        if args.output:
            write_report(args.output, args.host, args.port, status, tracker, token)
            print("调试报告已保存。", flush=True)
        if args.follow:
            print("正在读取新增日志；按 Ctrl+C 停止。", flush=True)
            last_refresh = time.monotonic()
            while True:
                time.sleep(1.0)
                entries, notices = tracker.poll(client)
                _print_logs(entries, notices, token)
                if time.monotonic() - last_refresh >= 5.0:
                    status = client.status()
                    if args.output:
                        write_report(args.output, args.host, args.port, status, tracker, token)
                    last_refresh = time.monotonic()
    except KeyboardInterrupt:
        print("\n已停止读取日志。", flush=True)
    except DebugError as error:
        print("错误：" + str(redact(str(error), token)), file=sys.stderr)
        exit_code = 1
    finally:
        if args.output and status is not None:
            try:
                write_report(args.output, args.host, args.port, status, tracker, token)
            except DebugError as error:
                print("错误：" + str(redact(str(error), token)), file=sys.stderr)
                exit_code = 1
    return exit_code


if __name__ == "__main__":
    raise SystemExit(main())

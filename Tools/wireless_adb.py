#!/usr/bin/env python3
"""Pair/connect Android wireless ADB and run CarLife's read-only diagnostics.

Enable Android's Wireless debugging manually before using this tool. Pairing
and connection use the different endpoints displayed on the phone. A pairing
code is read without echo and passed only through adb's standard input.
"""
from __future__ import annotations

import argparse
import getpass
import ipaddress
from pathlib import Path
import re
import subprocess
import sys
import warnings


ADB_TIMEOUT_SECONDS = 45
DIAGNOSE_TIMEOUT_SECONDS = 90


def default_adb() -> str:
    name = "adb.exe" if sys.platform == "win32" else "adb"
    bundled = Path(__file__).resolve().parent.parent / ".tools" / "platform-tools" / name
    return str(bundled) if bundled.is_file() else "adb"


def valid_endpoint(value: str) -> str:
    """Accept a literal unicast IPv4 address and one decimal TCP port only."""
    if value.count(":") != 1:
        raise argparse.ArgumentTypeError("地址格式必须是 IPv4:端口，例如 192.168.1.73:37183")
    host, port_text = value.split(":", 1)
    try:
        address = ipaddress.IPv4Address(host)
    except ipaddress.AddressValueError as error:
        raise argparse.ArgumentTypeError("必须填写完整 IPv4 地址，不能使用网址、主机名或 IPv6") from error
    if address.is_unspecified or host.startswith("0.") or int(address) >= 0xE0000000:
        raise argparse.ArgumentTypeError("必须填写可连接的单播 IPv4 地址")
    if not re.fullmatch(r"[0-9]{1,5}", port_text) or not 1 <= int(port_text) <= 65535:
        raise argparse.ArgumentTypeError("端口必须是 1–65535 的十进制整数")
    return f"{address}:{int(port_text)}"


def valid_adb(value: str) -> str:
    if not value or "\x00" in value or Path(value).suffix.lower() in (".bat", ".cmd"):
        raise argparse.ArgumentTypeError("--adb 应指向 adb 可执行文件，不支持批处理脚本")
    return value


def _failure_hint(output: str) -> str:
    """Return fixed messages only: adb output may echo a pairing secret."""
    text = output.lower()
    if any(word in text for word in ("refused", "actively refused", "10061")):
        return "目标拒绝连接。请检查手机页面的端口，配对端口不能用于 connect。"
    if any(word in text for word in ("timed out", "timeout", "unreachable", "no route")):
        return "目标不可达或超时。请确认电脑和手机的网络路径可达。"
    if any(word in text for word in ("unknown command", "usage: adb", "unrecognized")):
        return "ADB 可能过旧。请使用 Android SDK Platform-Tools 中支持 pair 的版本。"
    if any(word in text for word in ("authentication", "pairing failed", "protocol fault")):
        return "配对或认证失败。请重新打开手机的配对码页面并使用新代码。"
    return "请确认无线调试仍已开启，并重新核对手机显示的地址、端口及配对状态。"


def exchange(adb: str, action: str, endpoint: str, code: str | None = None) -> int:
    """Run only pair/connect; never print raw subprocess output or exceptions."""
    if action not in ("pair", "connect"):
        raise ValueError("unsupported ADB action")
    command = [adb, action, endpoint]
    try:
        result = subprocess.run(
            command, input=code + "\n" if code is not None else None,
            stdin=None if code is not None else subprocess.DEVNULL,
            stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            text=True, encoding="utf-8", errors="replace",
            timeout=ADB_TIMEOUT_SECONDS, shell=False,
        )
    except subprocess.TimeoutExpired:
        print("ADB 连接操作超时；请核对网络和手机页面的当前端口。", file=sys.stderr)
        return 1
    except OSError:
        print("无法启动 ADB；请安装官方 Platform-Tools，或使用 --adb 指定 adb.exe 路径。", file=sys.stderr)
        return 2
    except KeyboardInterrupt:
        print("ADB 操作已取消。", file=sys.stderr)
        return 130

    output = (result.stdout or "") + "\n" + (result.stderr or "")
    markers = ("successfully paired to",) if action == "pair" else ("connected to", "already connected to")
    # Some adb versions report a failed connection with exit code 0.
    # With piped input, adb's prompt and success message can share one line.
    lines = [line.strip().lower() for line in output.splitlines()]
    if action == "pair":
        lines = [line.removeprefix("enter pairing code:").lstrip() for line in lines]
    succeeded = result.returncode == 0 and any(line.startswith(markers) for line in lines)
    if not succeeded:
        print("ADB 操作失败：" + _failure_hint(output), file=sys.stderr)
        return 1
    if action == "pair":
        print("配对成功。请返回手机无线调试主页面，使用其连接端口运行 connect。")
    else:
        print("无线 ADB 已连接。可以对相同地址运行 diagnose 采集只读诊断。")
    return 0


def pair(adb: str, endpoint: str) -> int:
    try:
        # Refuse getpass's fallback to echoed input when no secure console exists.
        with warnings.catch_warnings():
            warnings.simplefilter("error", getpass.GetPassWarning)
            code = getpass.getpass("请输入手机显示的 6 位配对码（不回显）：")
    except getpass.GetPassWarning:
        print("当前终端不支持隐藏输入；请在交互式 PowerShell/终端中运行 pair。", file=sys.stderr)
        return 2
    except (EOFError, KeyboardInterrupt):
        print("配对已取消。", file=sys.stderr)
        return 130
    if not re.fullmatch(r"[0-9]{6}", code):
        print("配对码必须是 6 位数字；未发送配对请求。", file=sys.stderr)
        return 2
    return exchange(adb, "pair", endpoint, code)


def diagnose(adb: str, endpoint: str, output: Path | None) -> int:
    script = Path(__file__).resolve().with_name("diagnose_phone.py")
    if not script.is_file():
        print("缺少同目录的 diagnose_phone.py，请使用完整工程中的 Tools 目录。", file=sys.stderr)
        return 2
    command = [sys.executable, str(script), "--adb", adb, "--serial", endpoint]
    if output is not None:
        command.extend(("--output", str(output)))
    try:
        # The existing helper filters diagnostic output; inherit its stdout/stderr.
        result = subprocess.run(command, stdin=subprocess.DEVNULL, shell=False,
                                timeout=DIAGNOSE_TIMEOUT_SECONDS)
    except subprocess.TimeoutExpired:
        print("只读诊断超时，请检查无线 ADB 连接后重试。", file=sys.stderr)
        return 1
    except OSError:
        print("无法启动只读诊断脚本，请检查 Python 和工程文件。", file=sys.stderr)
        return 2
    except KeyboardInterrupt:
        print("只读诊断已取消。", file=sys.stderr)
        return 130
    return result.returncode if result.returncode >= 0 else 1


def main(argv: list[str] | None = None) -> int:
    for stream in (sys.stdout, sys.stderr):
        if hasattr(stream, "reconfigure"):
            stream.reconfigure(encoding="utf-8")
    parser = argparse.ArgumentParser(description="Android 无线 ADB 配对、连接与 CarLife 只读诊断")
    parser.add_argument("--adb", type=valid_adb, default=default_adb(),
                        help="ADB 路径，优先项目 .tools 再找 PATH；放在子命令前")
    commands = parser.add_subparsers(dest="action", required=True)
    pair_parser = commands.add_parser("pair", help="使用手机配对码页面显示的地址；交互输入配对码")
    pair_parser.add_argument("endpoint", type=valid_endpoint, metavar="IPv4:PAIR_PORT")
    connect_parser = commands.add_parser("connect", help="使用手机无线调试主页面显示的连接地址")
    connect_parser.add_argument("endpoint", type=valid_endpoint, metavar="IPv4:CONNECT_PORT")
    diagnose_parser = commands.add_parser("diagnose", help="诊断已连接设备；先运行 connect")
    diagnose_parser.add_argument("endpoint", type=valid_endpoint, metavar="IPv4:CONNECT_PORT")
    diagnose_parser.add_argument("--output", type=Path, help="将现有只读诊断保存为 JSON 文件")
    args = parser.parse_args(argv)
    if args.action == "pair":
        return pair(args.adb, args.endpoint)
    if args.action == "connect":
        return exchange(args.adb, "connect", args.endpoint)
    return diagnose(args.adb, args.endpoint, args.output)


if __name__ == "__main__":
    raise SystemExit(main())

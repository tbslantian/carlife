#!/usr/bin/env python3
"""Read-only Samsung CarLife connection diagnostics (Python standard library only).

Run while the phone is on its CarLife WLAN/hotspot connection page. ADB is
used only to read addresses, listening sockets and two package versions.
Optional --host probes only the documented CarLife TCP ports, without sending
application data. Neither an open port nor a successful probe proves CarLife
protocol compatibility.
"""
from __future__ import annotations

import argparse
from datetime import datetime, timezone
import errno
import ipaddress
import json
from pathlib import Path
import re
import socket
import subprocess
import sys
import time


CHANNELS = {
    7240: "command", 8240: "video", 9240: "media", 9241: "tts",
    9242: "voice", 9340: "touch", 9440: "data",
}
PACKAGES = ("com.samsung.android.carlink", "com.baidu.carlife.samsung")


def valid_host(value: str) -> str:
    try:
        address = ipaddress.IPv4Address(value)
    except ipaddress.AddressValueError as error:
        raise argparse.ArgumentTypeError("--host 必须是完整 IPv4 地址，不能是网址或主机名") from error
    if value.split(".", 1)[0] == "0" or int(address) >= int(ipaddress.IPv4Address("224.0.0.0")):
        raise argparse.ArgumentTypeError("--host 必须是单播 IPv4 地址")
    return str(address)


def parse_devices(text: str) -> list[tuple[str, str]]:
    result = []
    for line in text.splitlines():
        parts = line.split()
        if len(parts) >= 2 and not line.startswith(("List of devices", "*")):
            result.append((parts[0], parts[1]))
    return result


def select_device(devices: list[tuple[str, str]], requested: str | None) -> tuple[str | None, str]:
    if requested is not None:
        matches = [item for item in devices if item[0] == requested]
        if not matches:
            return None, "指定设备未出现在 adb devices 中"
        if matches[0][1] != "device":
            return None, f"指定设备不可用，ADB 状态：{matches[0][1]}"
        return requested, "ready"
    if len(devices) > 1:
        return None, "检测到多台设备，请使用 --serial 明确选择；本次未执行设备命令"
    if not devices:
        return None, "未检测到 ADB 设备；连接 USB 并在手机上允许调试后重试"
    serial, state = devices[0]
    return (serial, "ready") if state == "device" else (None, f"ADB 设备不可用，状态：{state}")


def parse_addresses(text: str) -> list[dict]:
    result = []
    interface = None
    for line in text.splitlines():
        header = re.match(r"^\d+:\s+([^:]+):", line)
        if header:
            interface = header.group(1).split("@", 1)[0]
        entry = re.search(r"\binet\s+(\d+\.\d+\.\d+\.\d+)/(\d+)\b", line)
        if entry:
            try:
                value = ipaddress.IPv4Interface(entry.group(1) + "/" + entry.group(2))
            except ValueError:
                continue
            scope = re.search(r"\bscope\s+(\S+)", line)
            result.append({"interface": interface, "address": str(value.ip),
                           "prefix_length": value.network.prefixlen,
                           "scope": scope.group(1) if scope else None})
    return result


def binding_kind(host: str) -> str:
    host = host.strip("[]")
    if host == "*":
        return "wildcard-unspecified-family"
    try:
        address = ipaddress.ip_address(host.split("%", 1)[0])
    except ValueError:
        return "unknown"
    if address.is_loopback:
        return "loopback-only"
    if address.is_unspecified:
        return "wildcard-ipv4" if address.version == 4 else "wildcard-ipv6"
    return "interface-address"


def parse_listeners(text: str, tool: str) -> dict:
    result, unparsed = [], []
    for line in text.splitlines():
        parts = line.split()
        if not parts or line.startswith(("State", "Netid", "Active", "Proto")):
            continue
        local = None
        if tool == "ss" and parts[0] == "LISTEN" and len(parts) >= 5:
            local = parts[3]
        elif tool == "ss" and len(parts) >= 6 and parts[1] == "LISTEN":
            local = parts[4]
        elif tool == "netstat" and parts[0].startswith("tcp") and len(parts) >= 6 and "LISTEN" in parts:
            local = parts[3]
        if local is None:
            # Record only potentially relevant rows, without retaining unrelated sockets.
            if any(re.search(rf":{port}\b", line) for port in CHANNELS):
                unparsed.append(line[:300])
            continue
        try:
            host, port_text = local.rsplit(":", 1)
            port = int(port_text)
        except (ValueError, TypeError):
            continue
        if port in CHANNELS:
            result.append({"channel": CHANNELS[port], "port": port,
                           "bind_address": host.strip("[]"), "bind_kind": binding_kind(host)})
    return {"listeners": result, "unparsed_relevant_rows": unparsed[:20],
            "unparsed_relevant_rows_omitted": max(0, len(unparsed) - 20)}


def parse_package(text: str, package: str) -> dict:
    versions = {}
    for line in text.splitlines():
        code = re.search(r"\bversionCode=(\S+)", line)
        name = re.match(r"\s*versionName=(.*)", line)
        if code and "version_code" not in versions:
            versions["version_code"] = code.group(1)
        if name and "version_name" not in versions:
            versions["version_name"] = name.group(1).strip()
    lower = text.lower()
    if versions:
        state = "version-observed"
    elif "unable to find package" in lower or "unknown package" in lower:
        state = "package-not-found"
    else:
        state = "unknown"
    return {"package": package, "status": state, **versions}


def ss_unavailable(result: dict) -> bool:
    if result["status"] != "completed":
        return False
    text = (result["stdout"] + "\n" + result["stderr"]).lower()
    return result["return_code"] == 127 or ("ss" in text and any(
        marker in text for marker in ("not found", "inaccessible", "unknown command")))


def error_kind(error: OSError) -> str:
    code = error.errno
    win = getattr(error, "winerror", None)
    if isinstance(error, (TimeoutError, socket.timeout)) or code == errno.ETIMEDOUT or win == 10060:
        return "timeout"
    if code == errno.ECONNREFUSED or win == 10061:
        return "refused"
    if code in (errno.ENETUNREACH, errno.EHOSTUNREACH, errno.ENETDOWN) or win in (10050, 10051, 10065):
        return "route-unavailable"
    if code in (errno.EACCES, errno.EPERM) or win == 10013:
        return "permission-denied"
    return "error"


def probe_port(host: str, port: int, timeout: float = 2.0) -> dict:
    started = time.monotonic()
    result = {"channel": CHANNELS.get(port, "test"), "port": port}
    try:
        # TCP connect/close only. Do not send a probe payload or CarLife command.
        with socket.create_connection((host, port), timeout=min(timeout, 2.0)):
            result["status"] = "tcp-open"
    except OSError as error:
        result.update(status=error_kind(error), error=str(error), errno=error.errno,
                      winerror=getattr(error, "winerror", None))
    result["elapsed_ms"] = round((time.monotonic() - started) * 1000)
    return result


def execute(command: list[str], timeout: float = 10.0) -> dict:
    try:
        process = subprocess.run(command, capture_output=True, text=True, encoding="utf-8",
                                 errors="replace", timeout=timeout, shell=False)
        return {"status": "completed", "return_code": process.returncode,
                "stdout": process.stdout, "stderr": process.stderr}
    except subprocess.TimeoutExpired:
        return {"status": "timeout", "return_code": None, "stdout": "",
                "stderr": f"命令超过 {timeout:g} 秒，输出不可用"}
    except OSError as error:
        return {"status": "unavailable", "return_code": None, "stdout": "", "stderr": str(error)}


def command_record(command: list[str], result: dict, output: object) -> dict:
    display = command.copy()
    stderr = result["stderr"]
    if "-s" in display:
        stderr = stderr.replace(display[display.index("-s") + 1], "<selected-device>")
        display[display.index("-s") + 1] = "<selected-device>"
    return {"command": display, "status": result["status"], "return_code": result["return_code"],
            "stderr": stderr[:2000], "stderr_omitted": max(0, len(stderr) - 2000),
            "output": output}


def collect_adb(adb: str, serial: str | None) -> dict:
    commands = []
    command = [adb, "devices"]
    result = execute(command)
    devices = parse_devices(result["stdout"]) if result["return_code"] == 0 else []
    # Serial identifiers are used only for selection, not retained in the report.
    commands.append(command_record(command, result, {"device_states": [state for _, state in devices]}))
    if result["status"] != "completed" or result["return_code"] != 0:
        return {"status": "unavailable", "message": "ADB 不可用；可继续查看显式 --host 的 TCP 检测结果",
                "commands": commands}
    selected, status = select_device(devices, serial)
    if selected is None:
        return {"status": "device-selection-required", "message": status, "commands": commands}
    prefix = [adb, "-s", selected, "shell"]
    command = prefix + ["ip", "-4", "addr", "show"]
    result = execute(command)
    addresses = parse_addresses(result["stdout"]) if result["return_code"] == 0 else []
    commands.append(command_record(command, result, {"ipv4_addresses": addresses}))
    command = prefix + ["ss", "-lnt"]
    result = execute(command)
    if ss_unavailable(result):
        commands.append(command_record(command, result, {"unavailable": "ss 命令不可用，尝试 netstat"}))
        command = prefix + ["netstat", "-lnt"]
        result = execute(command)
        listener_tool = "netstat"
    else:
        listener_tool = "ss"
    diagnostics = (result["stdout"] + "\n" + result["stderr"]).lower()
    denied_or_failed = any(marker in diagnostics for marker in (
        "permission denied", "operation not permitted", "cannot open netlink", "failed to open"))
    usable = result["status"] == "completed" and result["return_code"] == 0 and not denied_or_failed
    listener_data = parse_listeners(result["stdout"], listener_tool) if usable else {
        "listeners": [], "unavailable": "无法读取监听列表，不能按空列表解释"}
    commands.append(command_record(command, result, listener_data))
    packages = []
    for package in PACKAGES:
        command = prefix + ["dumpsys", "package", package]
        result = execute(command)
        package_data = parse_package(result["stdout"], package) if result["return_code"] == 0 else {
            "package": package, "status": "unavailable"}
        packages.append(package_data)
        commands.append(command_record(command, result, package_data))
    observed_ports = {row["port"] for row in listener_data["listeners"]}
    parser_complete = usable and not listener_data.get("unparsed_relevant_rows")
    return {"status": "collected", "commands": commands, "ipv4_addresses": addresses,
            "listener_observation": listener_data, "packages": packages,
            "ports_without_observed_listener": sorted(set(CHANNELS) - observed_ports) if parser_complete else None,
            "interpretation": [
                "loopback-only：该条监听仅用于手机本机，iPad 无法通过手机 Wi-Fi 地址直接访问它。",
                "wildcard-ipv4/interface-address：存在可供外部访问的绑定候选；仍需验证路由和防火墙。",
                "wildcard-ipv6/*：是否同时接受 IPv4 连接未知，不能据此判断可直连。",
                "没有观察到监听只描述采集时刻；权限限制、引擎启动条件和地址变化仍需核实。",
            ]}


def main(argv: list[str] | None = None) -> int:
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8")
    parser = argparse.ArgumentParser(description=__doc__)
    local_adb = Path(__file__).resolve().parent.parent / ".tools" / "platform-tools" / ("adb.exe" if sys.platform == "win32" else "adb")
    parser.add_argument("--adb", default=str(local_adb) if local_adb.is_file() else "adb",
                        help="ADB 可执行文件路径（优先项目 .tools 中的 adb，其次 PATH）")
    parser.add_argument("--serial", help="ADB 设备序列号；多设备时必须显式指定，不写入报告")
    parser.add_argument("--host", type=valid_host, help="可选：待核实的手机单播 IPv4 地址")
    parser.add_argument("--include-data", action="store_true", help="TCP 检测额外包含 DATA 9440")
    parser.add_argument("--output", type=Path, help="JSON 输出文件；省略则输出至终端")
    args = parser.parse_args(argv)
    report = {
        "schema": "carlifepad-phone-diagnostic-v1",
        "captured_at_utc": datetime.now(timezone.utc).isoformat(),
        "adb": collect_adb(args.adb, args.serial),
        "limitations": [
            "只读采集，不执行 root、安装、启动应用、端口转发或系统设置变更。",
            "版本输出仅保留版本名和版本号；不采集 logcat、账号、设备标识或完整 dumpsys。",
            "TCP 检测从运行此脚本的电脑发起，不能证明 iPad 的网络路径相同。",
            "TCP 成功仅证明端口接受连接；未验证 CarLife 握手、鉴权、视频或触控。",
            "被拒绝可能是无监听、目标 IP 错误或网络策略明确拒绝；不能单凭它确定原因。",
        ],
    }
    if args.host:
        ports = list(CHANNELS) if args.include_data else [port for port in CHANNELS if port != 9440]
        report["tcp_probe"] = {"host": args.host, "timeout_per_port_seconds": 2,
                               "application_bytes_sent": 0,
                               "ports": [probe_port(args.host, port) for port in ports]}
    text = json.dumps(report, ensure_ascii=False, indent=2) + "\n"
    if args.output:
        try:
            args.output.write_text(text, encoding="utf-8")
        except OSError as error:
            print(f"无法写入报告：{error}", file=sys.stderr)
            return 1
        print(f"诊断报告已保存：{args.output}")
    else:
        print(text, end="")
    return 2 if report["adb"]["status"] == "device-selection-required" else 0


if __name__ == "__main__":
    raise SystemExit(main())

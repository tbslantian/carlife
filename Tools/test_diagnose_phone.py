#!/usr/bin/env python3
"""Focused parser/selection tests and real loopback TCP checks; no phone required."""
import argparse
import errno
import socket
import threading
import unittest
from unittest.mock import patch

from diagnose_phone import (CHANNELS, binding_kind, collect_adb, command_record, error_kind,
                            parse_addresses, parse_devices, parse_listeners,
                            parse_package, probe_port, select_device,
                            ss_unavailable, valid_host)


class PhoneDiagnosticTests(unittest.TestCase):
    def test_ipv4_rejects_url_broadcast_multicast_and_ambiguous_forms(self):
        self.assertEqual(valid_host("10.74.49.12"), "10.74.49.12")
        self.assertEqual(valid_host("127.0.0.1"), "127.0.0.1")
        for value in ("http://10.1.2.3", "10.1.2", "01.2.3.4", "0.0.0.0", "224.0.0.1",
                      "255.255.255.255", "10.1.2.3;whoami", "::1"):
            with self.subTest(value=value), self.assertRaises(argparse.ArgumentTypeError):
                valid_host(value)

    def test_device_selection_never_guesses_among_multiple_devices(self):
        devices = parse_devices("List of devices attached\nUSB-A\tdevice\n10.1.2.3:5555\tdevice\n")
        self.assertIsNone(select_device(devices, None)[0])
        self.assertEqual(select_device(devices, "USB-A"), ("USB-A", "ready"))
        self.assertIsNone(select_device([("USB-A", "unauthorized")], None)[0])
        self.assertIsNone(select_device(devices, "missing")[0])

    def test_addresses_preserve_interface_and_prefix_without_other_fields(self):
        text = """1: lo: <LOOPBACK,UP> mtu 65536
    inet 127.0.0.1/8 scope host lo
2: wlan0: <UP> mtu 1500
    inet 192.168.1.73/24 brd 192.168.1.255 scope global wlan0
3: rmnet_data0@rmnet0: <UP> mtu 1500
    inet 10.74.49.12/30 scope global rmnet_data0
"""
        result = parse_addresses(text)
        self.assertEqual([row["interface"] for row in result], ["lo", "wlan0", "rmnet_data0"])
        self.assertEqual(result[1], {"interface": "wlan0", "address": "192.168.1.73",
                                     "prefix_length": 24, "scope": "global"})

    def test_ss_binding_families_and_unrelated_sockets(self):
        text = """State Recv-Q Send-Q Local Address:Port Peer Address:Port
LISTEN 0 50 127.0.0.1:7240 *:*
LISTEN 0 50 0.0.0.0:8240 0.0.0.0:*
LISTEN 0 50 [::]:9240 [::]:*
LISTEN 0 50 *:9241 *:*
LISTEN 0 50 192.168.1.73:9340 *:*
LISTEN 0 50 127.0.0.1:9999 *:*
"""
        result = parse_listeners(text, "ss")
        self.assertEqual([row["bind_kind"] for row in result["listeners"]],
                         ["loopback-only", "wildcard-ipv4", "wildcard-ipv6",
                          "wildcard-unspecified-family", "interface-address"])
        self.assertNotIn(9999, [row["port"] for row in result["listeners"]])
        self.assertEqual(binding_kind("[::1]"), "loopback-only")

    def test_netstat_and_parse_gaps_remain_explicit(self):
        result = parse_listeners("tcp 0 0 0.0.0.0:7240 0.0.0.0:* LISTEN\nunknown :8240\n", "netstat")
        self.assertEqual(result["listeners"][0]["port"], 7240)
        self.assertEqual(result["unparsed_relevant_rows"], ["unknown :8240"])

    def test_package_keeps_only_versions(self):
        result = parse_package(" userId=123\n versionCode=123456 minSdk=28\n versionName=2.4\n serial=secret\n",
                               "com.baidu.carlife.samsung")
        self.assertEqual(result, {"package": "com.baidu.carlife.samsung", "status": "version-observed",
                                  "version_code": "123456", "version_name": "2.4"})
        self.assertEqual(parse_package("Unable to find package: test", "test")["status"], "package-not-found")

    def test_fallback_only_for_missing_ss(self):
        result = {"status": "completed", "return_code": 127, "stdout": "", "stderr": "ss: not found"}
        self.assertTrue(ss_unavailable(result))
        self.assertFalse(ss_unavailable({**result, "return_code": 1, "stderr": "ss: Permission denied"}))
        self.assertFalse(ss_unavailable({**result, "status": "timeout"}))

    def test_error_classification_and_serial_redaction(self):
        self.assertEqual(error_kind(ConnectionRefusedError(errno.ECONNREFUSED, "refused")), "refused")
        self.assertEqual(error_kind(TimeoutError()), "timeout")
        self.assertEqual(error_kind(OSError(errno.EHOSTUNREACH, "no route")), "route-unavailable")
        result = {"status": "completed", "return_code": 0, "stderr": ""}
        command = ["adb", "-s", "private-device", "shell", "ss", "-lnt"]
        self.assertEqual(command_record(command, result, {})["command"][2], "<selected-device>")
        self.assertEqual(command[2], "private-device")

    def test_permission_diagnostic_never_becomes_absent_listeners(self):
        def fake_execute(command):
            output = ""
            if command[-1] == "devices":
                output = "List of devices attached\nprivate-device\tdevice\n"
            elif "ss" in command:
                # Some wrappers still exit 0 when their diagnostic says no access.
                output = "ss: cannot open netlink socket: Permission denied\n"
            return {"status": "completed", "return_code": 0, "stdout": output, "stderr": ""}

        with patch("diagnose_phone.execute", side_effect=fake_execute):
            report = collect_adb("adb", None)
        self.assertIsNone(report["ports_without_observed_listener"])
        self.assertIn("unavailable", report["listener_observation"])

    def test_real_tcp_probe_sends_no_application_bytes(self):
        with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as server:
            server.bind(("127.0.0.1", 0))
            server.listen(1)
            server.settimeout(3)
            received = []

            def accept():
                connection, _ = server.accept()
                with connection:
                    connection.settimeout(3)
                    received.append(connection.recv(1024))

            worker = threading.Thread(target=accept, daemon=True)
            worker.start()
            result = probe_port("127.0.0.1", server.getsockname()[1])
            worker.join(4)
            self.assertFalse(worker.is_alive())
            self.assertEqual(result["status"], "tcp-open")
            self.assertEqual(received, [b""])

    def test_real_negative_tcp_probe_is_bounded(self):
        # Windows can silently discard SYNs for a bound, non-listening socket;
        # Unix usually refuses them. Both observations must remain distinct.
        with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as reserved:
            reserved.bind(("127.0.0.1", 0))
            result = probe_port("127.0.0.1", reserved.getsockname()[1])
            self.assertIn(result["status"], ("refused", "timeout"))
            self.assertLess(result["elapsed_ms"], 3500)

    def test_only_fixed_carlife_ports_are_cli_candidates(self):
        self.assertEqual(list(CHANNELS), [7240, 8240, 9240, 9241, 9242, 9340, 9440])


if __name__ == "__main__":
    unittest.main()

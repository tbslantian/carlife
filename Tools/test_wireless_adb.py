#!/usr/bin/env python3
"""Wireless ADB helper tests. No real adb process or phone is used."""
import argparse
import contextlib
import getpass
import io
from pathlib import Path
import subprocess
import sys
import unittest
from unittest.mock import patch

import wireless_adb


ENDPOINT = "192.168.1.73:37183"
CODE = "462891"


class WirelessADBTests(unittest.TestCase):
    def invoke(self, arguments):
        stdout, stderr = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(stdout), contextlib.redirect_stderr(stderr):
            status = wireless_adb.main(arguments)
        return status, stdout.getvalue() + stderr.getvalue()

    def test_valid_endpoints(self):
        for value in (ENDPOINT, "127.0.0.1:1", "10.0.0.1:65535"):
            self.assertEqual(wireless_adb.valid_endpoint(value), value)

    def test_reject_ambiguous_and_non_unicast_endpoints(self):
        for value in ("host:5555", "10.1.2:5555", "010.1.2.3:5555", "::1:5555",
                      "http://10.1.2.3:5555", "0.0.0.0:5555", "0.1.2.3:5555",
                      "224.0.0.1:5555", "255.255.255.255:5555", "10.1.2.3:0",
                      "10.1.2.3:65536", "10.1.2.3:-1", "10.1.2.3:+23", "10.1.2.3: 23",
                      "10.1.2.3:１２３", "10.1.2.3:5555;whoami", "10.1.2.3:5555\n"):
            with self.subTest(value=value), self.assertRaises(argparse.ArgumentTypeError):
                wireless_adb.valid_endpoint(value)

    def test_adb_is_executable_not_batch(self):
        self.assertEqual(wireless_adb.valid_adb("C:/Android SDK/platform-tools/adb.exe"),
                         "C:/Android SDK/platform-tools/adb.exe")
        for value in ("", "adb\x00.exe", "unsafe.cmd", "unsafe.BAT"):
            with self.subTest(value=value), self.assertRaises(argparse.ArgumentTypeError):
                wireless_adb.valid_adb(value)

    @patch("wireless_adb.getpass.getpass", return_value=CODE)
    @patch("wireless_adb.subprocess.run")
    def test_pair_code_uses_stdin_only_and_is_not_printed(self, run, prompt):
        run.return_value = subprocess.CompletedProcess([], 0,
            stdout=f"Successfully paired to {ENDPOINT} [guid=example]\n{CODE}", stderr=CODE)
        status, output = self.invoke(["--adb", "C:/Android SDK/adb.exe", "pair", ENDPOINT])
        self.assertEqual(status, 0)
        command = run.call_args.args[0]
        self.assertEqual(command, ["C:/Android SDK/adb.exe", "pair", ENDPOINT])
        self.assertNotIn(CODE, repr(command))
        self.assertEqual(run.call_args.kwargs["input"], CODE + "\n")
        self.assertIs(run.call_args.kwargs["shell"], False)
        self.assertEqual(run.call_args.kwargs["stdout"], subprocess.PIPE)
        self.assertEqual(run.call_args.kwargs["stderr"], subprocess.PIPE)
        self.assertNotIn(CODE, output)
        self.assertNotIn("guid=example", output)
        prompt.assert_called_once()

    @patch("wireless_adb.getpass.getpass", return_value="123 45")
    @patch("wireless_adb.subprocess.run")
    def test_invalid_code_never_sent_or_printed(self, run, prompt):
        status, output = self.invoke(["pair", ENDPOINT])
        self.assertEqual(status, 2)
        run.assert_not_called()
        self.assertNotIn("123 45", output)

    @patch("wireless_adb.getpass.getpass", return_value=CODE)
    @patch("wireless_adb.subprocess.run")
    def test_piped_pairing_prompt_and_success_on_same_line(self, run, prompt):
        run.return_value = subprocess.CompletedProcess([], 0,
            stdout=f"Enter pairing code: Successfully paired to {ENDPOINT}", stderr="")
        self.assertEqual(self.invoke(["pair", ENDPOINT])[0], 0)

    @patch("wireless_adb.subprocess.run")
    def test_cancel_or_insecure_console_never_runs_adb(self, run):
        for error, expected in ((EOFError(), 130), (KeyboardInterrupt(), 130),
                                (getpass.GetPassWarning("echo fallback"), 2)):
            with self.subTest(error=type(error)), patch("wireless_adb.getpass.getpass", side_effect=error):
                status, _ = self.invoke(["pair", ENDPOINT])
                self.assertEqual(status, expected)
        run.assert_not_called()

    @patch("wireless_adb.getpass.getpass", return_value=CODE)
    @patch("wireless_adb.subprocess.run")
    def test_pair_failure_does_not_expose_raw_output(self, run, prompt):
        run.return_value = subprocess.CompletedProcess([], 1, stdout=CODE,
                                                        stderr=f"pairing failed: {CODE}")
        status, output = self.invoke(["pair", ENDPOINT])
        self.assertEqual(status, 1)
        self.assertNotIn(CODE, output)
        self.assertIn("配对或认证失败", output)

    @patch("wireless_adb.getpass.getpass", return_value=CODE)
    @patch("wireless_adb.subprocess.run")
    def test_timeout_or_oserror_never_prints_subprocess_exception(self, run, prompt):
        for error, expected in ((subprocess.TimeoutExpired([CODE], 45, output=CODE, stderr=CODE), 1),
                                (FileNotFoundError(CODE), 2)):
            with self.subTest(error=type(error)):
                run.side_effect = error
                status, output = self.invoke(["pair", ENDPOINT])
                self.assertEqual(status, expected)
                self.assertNotIn(CODE, output)

    @patch("wireless_adb.subprocess.run")
    def test_connect_keeps_explicit_endpoint_and_disables_shell(self, run):
        run.return_value = subprocess.CompletedProcess([], 0, stdout=f"connected to {ENDPOINT}", stderr="")
        status, _ = self.invoke(["connect", ENDPOINT])
        self.assertEqual(status, 0)
        self.assertEqual(run.call_args.args[0], [wireless_adb.default_adb(), "connect", ENDPOINT])
        self.assertIs(run.call_args.kwargs["shell"], False)
        self.assertIsNone(run.call_args.kwargs["input"])
        self.assertEqual(run.call_args.kwargs["stdin"], subprocess.DEVNULL)

    @patch("wireless_adb.subprocess.run")
    def test_exit_zero_without_success_message_is_failure(self, run):
        run.return_value = subprocess.CompletedProcess([], 0, stdout="failed to connect: Connection refused", stderr="")
        status, output = self.invoke(["connect", ENDPOINT])
        self.assertEqual(status, 1)
        self.assertIn("目标拒绝连接", output)

    @patch("wireless_adb.subprocess.run")
    def test_already_connected_is_success(self, run):
        run.return_value = subprocess.CompletedProcess([], 0, stdout=f"already connected to {ENDPOINT}", stderr="")
        self.assertEqual(self.invoke(["connect", ENDPOINT])[0], 0)

    @patch("wireless_adb.subprocess.run")
    def test_diagnose_delegates_with_selected_serial_and_output(self, run):
        run.return_value = subprocess.CompletedProcess([], 0)
        status, _ = self.invoke(["--adb", "C:/SDK/adb.exe", "diagnose", ENDPOINT,
                                 "--output", "reports/phone diagnostic.json"])
        self.assertEqual(status, 0)
        self.assertEqual(run.call_args.args[0], [sys.executable,
            str(Path(wireless_adb.__file__).resolve().with_name("diagnose_phone.py")),
            "--adb", "C:/SDK/adb.exe", "--serial", ENDPOINT,
            "--output", str(Path("reports/phone diagnostic.json"))])
        self.assertIs(run.call_args.kwargs["shell"], False)
        self.assertNotIn("capture_output", run.call_args.kwargs)

    @patch("wireless_adb.subprocess.run")
    def test_diagnostic_failure_propagates(self, run):
        run.return_value = subprocess.CompletedProcess([], 2)
        self.assertEqual(self.invoke(["diagnose", ENDPOINT])[0], 2)
        run.side_effect = subprocess.TimeoutExpired([], 90)
        self.assertEqual(self.invoke(["diagnose", ENDPOINT])[0], 1)

    @patch("wireless_adb.Path.is_file", return_value=False)
    @patch("wireless_adb.subprocess.run")
    def test_missing_diagnostic_helper_is_reported_without_adb(self, run, exists):
        status, output = self.invoke(["diagnose", ENDPOINT])
        self.assertEqual(status, 2)
        self.assertIn("缺少同目录", output)
        run.assert_not_called()


if __name__ == "__main__":
    unittest.main()

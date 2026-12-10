# Validation record — 2026-12-10

## Executed on Windows

- `python Tools/check_swift_syntax.py`: 21 Swift files parse with no tree-sitter ERROR or missing nodes. This is syntax-only, not Swift compiler validation.
- `python Tools/verify_project.py`: all 12 App Swift files are referenced and compiled by the generated project; all 43 PBX objects, local package links, Info.plist and shared scheme are consistent.
- `python Tools/test_mock_phone.py`: 3 tests pass, including actual loopback TCP on 7 channels, fragmented headers, legacy handshake, encoded fixture delivery and touch/key receipt. These tests exercise the Python peer, not the iPad executable.
- Synthetic `test-pattern.h264`: decoded to completion by FFmpeg with exit code 0; 640×360, 15 FPS, 30 access units.
- Schema and Swift model field mappings were checked against the selected Apollo definitions and SwiftProtobuf 1.28.2 interfaces. Golden protocol bytes were independently checked with Python Protobuf.

Fixture SHA-256: `34c1311a416f531e1a026272be74b0371b970b046d6718774eb9d9374d86b024`.

## Included, but requires a Mac

- 22 XCTest cases in CarLifeCore: 6 frame parser tests and 16 session tests.
- `Tests/AnnexBTests/main.swift`: pure Foundation parser smoke test, compiled by `Tools/check_on_mac.sh`.
- iPad simulator build with Apple SDKs.
- VideoToolbox hardware decoding and physical iPad touch behavior.
- Real S26 Ultra discovery, handshake, video, touch and Bluetooth sound routing.

Run `bash Tools/check_on_mac.sh` before device testing. Keep its complete output if a compiler error occurs. The app uses public Apple frameworks and has no private CarPlay or MFi identity dependency.

## Current limitations

- Legacy CarLife 1.0 only; modern authentication and encryption explicitly fail.
- Actual Samsung compatibility has not been established.
- Requires one complete Annex B access unit per CarLife video payload; supports one active SPS/PPS pair.
- Single-pointer touch, foreground-only session; no microphone, media playback, voice-assistant or call implementation.
- Automatic discovery may need correctly provisioned multicast permission; manual IP is the default path.
- No claim of a measured 50 ms end-to-end latency.

## 0.1.1 connection diagnostics update

- User reports successful IPA compilation/installation of 0.1.0. Actual phone connections to two entered IPs returned ECONNREFUSED on all six channels; no handshake or decoded frame was observed. Those addresses' network roles remain unconfirmed.
- Added command-first connection, typed refusal/permission errors, independent connection-stage deadlines, independent discovery lifetime/counters, local IPv4 display/self-address rejection on device, and preservation of errors while visiting Settings.
- Added 12 Python diagnostic tests including real loopback connect/close with zero application bytes, listener/address parsing, permission failures that must not be treated as absent listeners, and explicit multi-device selection. These are tests of the diagnostic tool, not tests of iPadOS Network.framework.
- New Apple API code still requires Xcode typechecking and device testing. The previous successful IPA build does not validate these new changes.

## 0.2.0 remote diagnostics

- Added opt-in Wi-Fi HTTP server with per-start authentication token, bounded read-only status/log/export endpoints, and a browser dashboard. Backgrounding shuts down the listener.
- Added Python Windows/macOS client and wireless ADB helper; their local fixture tests do not establish device connectivity.
- Pure-Foundation HTTP parser/authentication/log-buffer tests are provided under `Tests/DebugHTTPTests` for optional Mac execution.
- GitHub workflow compiles and archives only; no test command is included, per the user's build request. Hardware validation is a separate Windows → iPad and Windows → phone task.

## 0.2.1 Samsung native handshake

- 0.2.0 compiled successfully on GitHub Actions at commit `79047b8`, without executing tests; user installed it on an iPad.
- Physical Windows → iPad debug requests (dashboard/status/logs/bundle) returned HTTP 200 with the current key, and 401 with an expired key. The Python debug client read status and exported a report successfully.
- Physical Windows → Samsung wireless ADB connection succeeded. Native CarLife startup initially stopped at Bluetooth/UI prerequisites and first-use consent; the user completed consent. The official exported wireless Activity started the service.
- Controlled phone handshake with textual channel `iPadCarLife-development` yielded authentication bool false. Changing only the channel to format-valid local development label `29990001` yielded true.
- Controlled receiver using the same truthful HU identity, six TCP channels and protocol 1.0 then completed auth ACK, feature exchange, video parameter ACK at 1280×720/30, and received a 3645-byte VIDEO 0x20001 payload. It did not validate iPad hardware decoding, touch or audio.
- The iPad now uses an explicit Samsung handshake profile reproducing that sequence. Firmware portability and complete end-to-end device validation remain open. GitHub remains compile-only.

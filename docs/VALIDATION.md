# Validation record — 2026-12-10

## Latest physical-device result: 0.2.1 (build 4)

- iPad debug HTTP confirmed installed app 0.2.1 (4), iPadOS 26.7.1; phone wireless ADB identified SM-S9080. Both devices used the same home LAN.
- After the official Samsung WLAN connection Activity started the native CarLife service, all six iPad TCP channels connected. Protocol version, bool authentication result, feature exchange and 1280×720 video setup succeeded.
- iPad decoded frames grew from 1089 to 1427 during a 25-second observation, with all channels connected. User confirmed the visible CarLife picture and successful tapping, swiping and Back on the iPad.
- Before native service startup, iPad received CMD 7240 ECONNREFUSED and did not begin a handshake. Reinstalling or changing video resolution was not needed to resolve that attempt.
- This is a limited validation of that device pair. Audio routing, longer stability and S26 Ultra remain unverified.

## 0.2.2 changes and validation boundary

- Automatic immersive video with a floating controls panel, bounded MOVE coalescing, network-path change handling, bounded diagnostic writes and video pipeline metrics/recovery are new in this version.
- Source/project/plist checks run locally. GitHub Actions archives with Xcode only; no automated tests run for this change. See the exact build result in the repository's Actions tab.
- New full-screen behavior, network changes and backlog recovery require another physical iPad check after installation. Earlier 0.2.1 success does not validate the new behavior.

## 0.2.3 letterboxing correction

- User screenshot of 0.2.2 confirms the projected 1280×720 image retains large bars above and below on an approximately 4:3 iPad viewport. Hiding the toolbar alone did not fill the video viewport.
- 0.2.3 defaults to a viewport-adaptive request with long edge 1280, and full-image stretch rendering. Aspect-fit and aspect-fill crop remain selectable with matching touch transforms. The first custom-size video setup timeout can retry once at 1280×720; security and network failures do not use this fallback.
- Only source/project static checks and GitHub archive compilation are performed for this change. Automated tests are not run. Custom-size acceptance, visual quality and real touch alignment need validation on the installed new build.

## 0.2.4 phone Bluetooth audio request

- User reported no sound on the phone's connected Bluetooth device while iPad projection worked. The previous receiver intentionally drained audio and omitted an explicit audio-transmission mode.
- Official SDK documentation defines AUDIO_TRANSMISSION_MODE=1 as Bluetooth. Static inspection of the exact Samsung CarLife 8.6.6 artifact confirmed FeatureConfigManager processes this value and switches music/navigation code to the phone Bluetooth path.
- The receiver now requests this mode by default with a pre-connection compatibility toggle. No physical car Bluetooth output is claimed by the receiver status.
- This version includes the 0.2.3 letterboxing fix. Compilation and static checks do not verify physical Bluetooth playback; music, navigation and call output must be checked after installation.

## 0.2.5 proportional display and automatic connection

- The 0.2.4 device snapshot requested 1280×960 but observed 1920×1080. Default stretching was therefore visibly distorted. The new default preserves the entire source aspect ratio; cropping and legacy stretching remain explicit choices.
- Foreground startup now watches the Wi-Fi route and automatically attempts network-scoped successful peers, migrated manual addresses, recognized UDP sources and the current Wi-Fi gateway. It does not scan a subnet or bypass protocol rejection.
- Discovery remains active during TCP connection and negotiation. Connection attempts are serial, transport failures back off, and explicit user disconnection pauses automatic attempts. Backgrounding stops the listener, timers and current connection.
- Source/Swift syntax/project validation and GitHub archive compilation are the only automated checks performed. No unit/UI tests are run. Device discovery, permission prompts, reconnect timing and visual/touch behavior require the new installed IPA.

## Initial baseline checks executed on Windows

- `python Tools/check_swift_syntax.py`: 21 Swift files parse with no tree-sitter ERROR or missing nodes. This is syntax-only, not Swift compiler validation.
- `python Tools/verify_project.py`: all 12 App Swift files are referenced and compiled by the generated project; all 43 PBX objects, local package links, Info.plist and shared scheme are consistent.
- `python Tools/test_mock_phone.py`: 3 tests pass, including actual loopback TCP on 7 channels, fragmented headers, legacy handshake, encoded fixture delivery and touch/key receipt. These tests exercise the Python peer, not the iPad executable.
- Synthetic `test-pattern.h264`: decoded to completion by FFmpeg with exit code 0; 640×360, 15 FPS, 30 access units.
- Schema and Swift model field mappings were checked against the selected Apollo definitions and SwiftProtobuf 1.28.2 interfaces. Golden protocol bytes were independently checked with Python Protobuf.

Fixture SHA-256: `34c1311a416f531e1a026272be74b0371b970b046d6718774eb9d9374d86b024`.

## Optional checks included in the initial source

- 22 XCTest cases in CarLifeCore: 6 frame parser tests and 16 session tests.
- `Tests/AnnexBTests/main.swift`: pure Foundation parser smoke test, compiled by `Tools/check_on_mac.sh`.
- iPad simulator build with Apple SDKs.
- VideoToolbox hardware decoding and physical iPad touch behavior.
- Real S26 Ultra discovery, handshake, video, touch and Bluetooth sound routing.

`bash Tools/check_on_mac.sh` explicitly runs the optional tests as well as a build; it is not part of the user's compile-only GitHub workflow. The app uses public Apple frameworks and has no private CarPlay or MFi identity dependency.

## Current limitations

- CarLife 1.0 with the tested Samsung bool authentication/profile; other challenge-response and encrypted modes explicitly fail.
- Samsung compatibility is limited to the tested SM-S9080/software combination above.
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

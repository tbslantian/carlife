# Sources and third-party notices

## CarWithin / OpenXPlay

- Repository: https://github.com/xmz28/CarWithin
- Reviewed revision: `7b3a5b697442d7e59028ff777a72aff5b3e5e0c3`
- License: AGPL-3.0-only for the combined distribution.
- `App/CarLifeOutput.swift` identifies the CarLife implementation as a Swift port of OpenXPlay-Stream, copyright 2026 OpenXPlay.org.
- This project's frame codec is adapted from the CarLife wire layout and parser in that file. Its sender-side implementation informed the role separation and protocol work; the original sender is not presented as a head-unit receiver.
- `App/H264Surface.swift`, `App/TailingH264Decoder.swift` and `App/LocalDiagnosticLog.swift` were reviewed for architecture. The media, touch and diagnostics implementation here is newly written for this project.
- The CarWithin private CarPlay interfaces, accessory identities, private keys and certificates are not included.

This project's Swift application and new protocol implementation are distributed under AGPL-3.0-only. The complete license is in `LICENSE`. Preserve these notices with redistributed source.

## Baidu Apollo-DuerOS protocol schema

- Mirror: https://github.com/fgrcwp/apollo-DuerOS
- Reviewed revision: `fddb0be12a24b501bee435a56be3f564a158fd39`
- Schema path: `CarLife-Android-Vehicle-V2.0/carlife-sdk/src/main/proto/`
- Legacy version reference: `CarLife-Android-Vehicle/.../CommonParams.java`, major 1, minor 0.
- Copyright 2017–2018 The Baidu Authors.
- License: Apache License, Version 2.0; see `LICENSES/Apache-2.0.txt`.

`Packages/CarLifeCore/Sources/CarLifeCore/carlife.proto` contains a wire-compatible subset with shorter message names. The field numbers, types and requiredness are retained. Included Swift model code was produced with a local bootstrap generator following SwiftProtobuf's generated interface; it is not falsely labelled as the output of an installed protoc plugin. The checked-in schema can be regenerated with the official tool using `Tools/regenerate_protos.sh`.

## SwiftProtobuf

- Repository: https://github.com/apple/swift-protobuf
- Dependency: exactly `1.28.2`, resolved by Swift Package Manager.
- Copyright Apple Inc. and the project authors.
- License: Apache License 2.0 with Runtime Library Exception; supplied by the dependency.

## Other research references

### DiPlay / xcertplay receiver engineering

- Repository: https://github.com/shihabal3amri/DiPlay
- Reviewed revision: `bf1238ee49dde1f23dd0b8ced1f46893107095f8`.
- Upstream receiver is based on xcertplay by shilapi, licensed under GPL version 3; DiPlay contributors retain their source attribution. The upstream license is included in `LICENSES/DiPlay-GPL-3.0.txt`.
- The `BacklogRecovery` policy in `App/Media/H264Decoder.swift` is a Swift adaptation of `shared/src/main/java/com/shilapi/xcertplay/media/VideoBacklogRecovery.kt`. Its original GPL-3.0 provenance is retained here; this combined application is distributed under AGPL-3.0-only.
- `VideoStats.kt`, `CarPlayController.kt`, `ExistingWifiManager.kt`, and `BoundedDiagnosticWriter.kt` informed the new video metrics, unsent MOVE coalescing, connection-path observation, and bounded diagnostic writer. Their platform/protocol code is not transplanted.
- No DiPlay CarPlay/iAP2/AirPlay protocol implementation, accessory credentials, signing assets, Apple icons, or BYD resources are included.

- https://github.com/SadykovIV/HSD-HeadUnit-Emulator — native LAN role, channel and discovery documentation.
- https://github.com/HUSTer2013/CarPToCarL-Samsung — Samsung-specific compatibility notes; not evidence of S26 Ultra support.
- https://github.com/MeshHun/carlife_pc_tool — read to cross-check roles and ports only. No code or documentation from this noncommercial project is included in this implementation.

## Synthetic media

`Tests/Fixtures/test-pattern.h264` is a generated FFmpeg `testsrc2` pattern (640×360, 15 FPS, 2 seconds). It contains no captured phone display or third-party recording. Reproduce with `Tools/create_fixture.py --ffmpeg /path/to/ffmpeg`. The FFmpeg executable is not distributed in this project.

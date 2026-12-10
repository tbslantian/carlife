#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
python3 Tools/generate_project.py
python3 Tools/verify_project.py
swift test --package-path Packages/CarLifeCore
mkdir -p build/checks
swiftc App/Media/AnnexBAccessUnit.swift Tests/AnnexBTests/main.swift -o build/checks/annexb-tests
build/checks/annexb-tests
swiftc App/Diagnostics/DebugHTTPProtocol.swift Tests/DebugHTTPTests/main.swift -o build/checks/debug-http-tests
build/checks/debug-http-tests
xcodebuild -project CarLifePad.xcodeproj -scheme CarLifePad \
  -configuration Debug -sdk iphonesimulator \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath build/DerivedData CODE_SIGNING_ALLOWED=NO build

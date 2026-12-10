#!/bin/bash
# Optional: Xcode builds use the checked-in Swift models, not this script.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
command -v protoc >/dev/null || { echo 'Install protobuf/protoc first, then retry.' >&2; exit 1; }
TOOL_ROOT="$ROOT/.build-tools/swift-protobuf-1.28.2"
if [ ! -d "$TOOL_ROOT/.git" ]; then
  mkdir -p "$ROOT/.build-tools"
  git clone --depth 1 --branch 1.28.2 https://github.com/apple/swift-protobuf.git "$TOOL_ROOT"
fi
swift build --package-path "$TOOL_ROOT" -c release --product protoc-gen-swift
BIN_DIR="$(swift build --package-path "$TOOL_ROOT" -c release --show-bin-path)"
PROTO_ROOT="$ROOT/Packages/CarLifeCore/Sources/CarLifeCore"
protoc --plugin="protoc-gen-swift=$BIN_DIR/protoc-gen-swift" \
  --proto_path="$PROTO_ROOT" --swift_out="$PROTO_ROOT/Generated" \
  --swift_opt=Visibility=Public "$PROTO_ROOT/carlife.proto"
swift test --package-path Packages/CarLifeCore

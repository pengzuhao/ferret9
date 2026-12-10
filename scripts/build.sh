#!/bin/bash
# Build Ferret9Core, ferret9-service, ferret9-cli, and Ferret9.
# Uses SwiftPM (`swift build -c release`) when available and healthy,
# and transparently falls back to direct `swiftc` module compilation if
# the local CommandLineTools PackageDescription manifest API is mismatched.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${1:-$ROOT/build/bin}"
ARCH="${FERRET9_ARCH:-$(uname -m)}"
mkdir -p "$OUT"

if [[ "${FERRET9_USE_SWIFTC:-0}" != "1" ]] && swift package --package-path "$ROOT" dump-package >/dev/null 2>&1; then
  echo "==> Building via SwiftPM (release, arch=$ARCH)"
  swift build -c release --arch "$ARCH" --package-path "$ROOT"
  BIN_DIR="$(swift build -c release --arch "$ARCH" --package-path "$ROOT" --show-bin-path)"
  cp "$BIN_DIR/ferret9-service" "$OUT/ferret9-service"
  cp "$BIN_DIR/ferret9-cli" "$OUT/ferret9-cli"
  cp "$BIN_DIR/Ferret9" "$OUT/Ferret9"
else
  echo "==> Building via swiftc module pipeline (release, arch=$ARCH)"
  SDK="$(xcrun --show-sdk-path)"
  TARGET="${ARCH}-apple-macosx14.0"
  WORK="$(mktemp -d /tmp/ferret9-build.XXXXXX)"
  trap 'rm -rf "$WORK"' EXIT

  FLAGS=(-O -swift-version 6 -target "$TARGET" -sdk "$SDK")
  swiftc "${FLAGS[@]}" -emit-library -static -emit-module \
    -module-name Ferret9Core \
    -emit-module-path "$WORK/Ferret9Core.swiftmodule" \
    "$ROOT"/Sources/Ferret9Core/*.swift \
    -o "$WORK/libFerret9Core.a"

  swiftc "${FLAGS[@]}" -I "$WORK" -L "$WORK" -lFerret9Core \
    -framework Security -framework Foundation \
    "$ROOT"/Sources/Ferret9Service/*.swift \
    -o "$OUT/ferret9-service"

  swiftc "${FLAGS[@]}" -I "$WORK" -L "$WORK" -lFerret9Core \
    -framework Security -framework Foundation \
    "$ROOT"/Sources/Ferret9CLI/*.swift \
    -o "$OUT/ferret9-cli"

  swiftc "${FLAGS[@]}" -I "$WORK" -L "$WORK" -lFerret9Core \
    -framework AppKit -framework Security -framework Foundation \
    "$ROOT"/Sources/Ferret9App/*.swift \
    -o "$OUT/Ferret9"
fi

echo "$OUT"

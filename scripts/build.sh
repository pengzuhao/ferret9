#!/bin/bash
# Build Ferret9Core, ferret9d (daemon), ferret9 (CLI), and Ferret9 (SwiftUI App).
# Uses SwiftPM when available and healthy; transparently falls back to direct swiftc
# module compilation when local CLT PackageDescription manifest API is mismatched.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${1:-$ROOT/build/bin}"
ARCH="${FERRET9_ARCH:-$(uname -m)}"
mkdir -p "$OUT"

if [[ "${FERRET9_USE_SWIFTC:-0}" != "1" ]] && swift package --package-path "$ROOT" dump-package >/dev/null 2>&1; then
  echo "==> Building Ferret9 v2 via SwiftPM (release, arch=$ARCH)"
  swift build -c release --arch "$ARCH" --package-path "$ROOT"
  BIN_DIR="$(swift build -c release --arch "$ARCH" --package-path "$ROOT" --show-bin-path)"
  cp "$BIN_DIR/ferret9d" "$OUT/ferret9d"
  cp "$BIN_DIR/ferret9" "$OUT/ferret9-cli"
  cp "$BIN_DIR/Ferret9" "$OUT/Ferret9"
else
  echo "==> Building Ferret9 v2 via swiftc module pipeline (release, arch=$ARCH)"
  SDK="$(xcrun --show-sdk-path)"
  TARGET="${ARCH}-apple-macosx14.0"
  WORK="$(mktemp -d /tmp/ferret9-build.XXXXXX)"
  trap 'rm -rf "$WORK"' EXIT

  CORE_FILES=()
  while IFS= read -r f; do CORE_FILES+=("$f"); done < <(find "$ROOT/Sources/Ferret9Core" -name '*.swift' | sort)

  FLAGS=(-O -swift-version 6 -target "$TARGET" -sdk "$SDK")

  swiftc "${FLAGS[@]}" -emit-library -static -emit-module \
    -module-name Ferret9Core \
    -emit-module-path "$WORK/Ferret9Core.swiftmodule" \
    "${CORE_FILES[@]}" \
    -o "$WORK/libFerret9Core.a"

  swiftc "${FLAGS[@]}" -I "$WORK" -L "$WORK" -lFerret9Core \
    -framework Security -framework Foundation -framework LocalAuthentication \
    "$ROOT"/Sources/Ferret9Daemon/*.swift \
    -o "$OUT/ferret9d"

  swiftc "${FLAGS[@]}" -I "$WORK" -L "$WORK" -lFerret9Core \
    -framework Security -framework Foundation -framework LocalAuthentication \
    "$ROOT"/Sources/Ferret9CLI/*.swift \
    -o "$OUT/ferret9-cli"

  swiftc "${FLAGS[@]}" -parse-as-library -I "$WORK" -L "$WORK" -lFerret9Core \
    -framework SwiftUI -framework AppKit -framework Security -framework Foundation \
    -framework LocalAuthentication -framework UniformTypeIdentifiers \
    "$ROOT"/Sources/Ferret9App/*.swift \
    -o "$OUT/Ferret9"
fi

echo "$OUT"

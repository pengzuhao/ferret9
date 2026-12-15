#!/bin/bash
# Build Ferret9Core, ferret9d (daemon), ferret9 (CLI), and Ferret9 (SwiftUI App).
# Supports single-arch fast local builds (default) and Universal 2 (arm64 + x86_64) via
# `--universal` or `FERRET9_UNIVERSAL=1`.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
UNIVERSAL="${FERRET9_UNIVERSAL:-0}"
OUT=""

for arg in "$@"; do
  case "$arg" in
    --universal) UNIVERSAL="1" ;;
    *) OUT="$arg" ;;
  esac
done
OUT="${OUT:-$ROOT/build/bin}"
mkdir -p "$OUT"

build_one_arch() {
  local arch="$1"
  local dest="$2"
  mkdir -p "$dest"

  if [[ "${FERRET9_USE_SWIFTC:-0}" != "1" ]] && swift package --package-path "$ROOT" dump-package >/dev/null 2>&1; then
    echo "==> Building Ferret9 v2 via SwiftPM (release, arch=$arch)"
    swift build -c release --arch "$arch" --package-path "$ROOT"
    local bin_dir
    bin_dir="$(swift build -c release --arch "$arch" --package-path "$ROOT" --show-bin-path)"
    cp "$bin_dir/ferret9d" "$dest/ferret9d"
    cp "$bin_dir/ferret9" "$dest/ferret9-cli"
    cp "$bin_dir/Ferret9" "$dest/Ferret9"
  else
    echo "==> Building Ferret9 v2 via swiftc module pipeline (release, arch=$arch)"
    local sdk target work
    sdk="$(xcrun --show-sdk-path)"
    target="${arch}-apple-macosx14.0"
    work="$(mktemp -d /tmp/ferret9-build.XXXXXX)"
    trap 'rm -rf "$work"' RETURN

    local core_files=()
    while IFS= read -r f; do core_files+=("$f"); done < <(find "$ROOT/Sources/Ferret9Core" -name '*.swift' | sort)

    local flags=(-O -swift-version 6 -target "$target" -sdk "$sdk")

    swiftc "${flags[@]}" -emit-library -static -emit-module \
      -module-name Ferret9Core \
      -emit-module-path "$work/Ferret9Core.swiftmodule" \
      "${core_files[@]}" \
      -o "$work/libFerret9Core.a"

    swiftc "${flags[@]}" -I "$work" -L "$work" -lFerret9Core \
      -framework Security -framework Foundation -framework LocalAuthentication -framework CoreBluetooth -framework IOBluetooth \
      "$ROOT"/Sources/Ferret9Daemon/*.swift \
      -o "$dest/ferret9d"

    swiftc "${flags[@]}" -I "$work" -L "$work" -lFerret9Core \
      -framework Security -framework Foundation -framework LocalAuthentication -framework CoreBluetooth -framework IOBluetooth \
      "$ROOT"/Sources/Ferret9CLI/*.swift \
      -o "$dest/ferret9-cli"

    swiftc "${flags[@]}" -parse-as-library -I "$work" -L "$work" -lFerret9Core \
      -framework SwiftUI -framework AppKit -framework CoreBluetooth -framework IOBluetooth -framework Security -framework Foundation \
      -framework LocalAuthentication -framework UniformTypeIdentifiers \
      "$ROOT"/Sources/Ferret9App/*.swift \
      -o "$dest/Ferret9"
  fi
}

if [[ "$UNIVERSAL" == "1" ]]; then
  STAGE="$(mktemp -d /tmp/ferret9-uni.XXXXXX)"
  trap 'rm -rf "$STAGE"' EXIT
  build_one_arch arm64 "$STAGE/arm64"
  build_one_arch x86_64 "$STAGE/x86_64"
  echo "==> Creating Universal 2 binaries via lipo (arm64 + x86_64)"
  for bin in ferret9d ferret9-cli Ferret9; do
    lipo -create "$STAGE/arm64/$bin" "$STAGE/x86_64/$bin" -output "$OUT/$bin"
    chmod 755 "$OUT/$bin"
  done
else
  ARCH="${FERRET9_ARCH:-$(uname -m)}"
  build_one_arch "$ARCH" "$OUT"
fi

echo "$OUT"

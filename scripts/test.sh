#!/bin/bash
# Run Ferret9 test suite (Swift Testing + guard verification).
# Prefers `swift test`; falls back to compiling Swift Testing tests directly
# against Apple's Testing.framework when local CLT PackageDescription is mismatched.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ARCH="$(uname -m)"

if [[ "${FERRET9_USE_SWIFTC:-0}" != "1" ]] && swift package --package-path "$ROOT" dump-package >/dev/null 2>&1; then
  echo "==> Running SwiftPM tests"
  swift test --package-path "$ROOT"
else
  echo "==> Running Swift Testing suite via swiftc + Testing.framework"
  SDK="$(xcrun --show-sdk-path)"
  DEV_DIR="$(xcode-select -p)"
  FW_DIR="$DEV_DIR/Library/Developer/Frameworks"
  PLUGIN_DIR="$DEV_DIR/usr/lib/swift/host/plugins/testing"
  WORK="$(mktemp -d /tmp/ferret9-test.XXXXXX)"
  trap 'rm -rf "$WORK"' EXIT

  FLAGS=(-g -swift-version 6 -target "${ARCH}-apple-macosx14.0" -sdk "$SDK")
  swiftc "${FLAGS[@]}" -emit-library -static -emit-module \
    -module-name Ferret9Core \
    -emit-module-path "$WORK/Ferret9Core.swiftmodule" \
    "$ROOT"/Sources/Ferret9Core/*.swift \
    -o "$WORK/libFerret9Core.a"

  cat > "$WORK/TestEntry.swift" <<'EOF'
import Darwin
import Testing

@main
struct Ferret9TestEntry {
    static func main() async {
        let code: Int32 = await Testing.__swiftPMEntryPoint()
        Darwin.exit(code)
    }
}
EOF

  swiftc "${FLAGS[@]}" \
    -I "$WORK" -L "$WORK" -lFerret9Core \
    -F "$FW_DIR" -framework Testing \
    -Xlinker -rpath -Xlinker "$FW_DIR" \
    -Xlinker -rpath -Xlinker "$DEV_DIR/Library/Developer/usr/lib" \
    -plugin-path "$PLUGIN_DIR" \
    -parse-as-library \
    -framework Security -framework Foundation \
    "$ROOT"/Tests/Ferret9CoreTests/*.swift "$WORK/TestEntry.swift" \
    -o "$WORK/ferret9-tests"

  "$WORK/ferret9-tests"
fi

echo "==> Running guard.py adapter checks"
for agent in cursor claude codex hermes trae copilot qoder lingma codebuddy kimi; do
  python3 "$ROOT/scripts/check-guard.py" "$agent" "$ROOT/scripts/guard.py"
done
echo "ALL TESTS PASSED"

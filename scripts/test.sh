#!/bin/bash
# Run Ferret9 v2 test suite (Swift Testing + guard verification).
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

  CORE_FILES=()
  while IFS= read -r f; do CORE_FILES+=("$f"); done < <(find "$ROOT/Sources/Ferret9Core" -name '*.swift' | sort)

  FLAGS=(-g -swift-version 6 -target "${ARCH}-apple-macosx14.0" -sdk "$SDK")
  swiftc "${FLAGS[@]}" -emit-library -static -emit-module \
    -module-name Ferret9Core \
    -emit-module-path "$WORK/Ferret9Core.swiftmodule" \
    "${CORE_FILES[@]}" \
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
    -framework Security -framework Foundation -framework LocalAuthentication -framework CoreBluetooth -framework IOBluetooth \
    "$ROOT"/Tests/Ferret9CoreTests/*.swift "$WORK/TestEntry.swift" \
    -o "$WORK/ferret9-tests"

  "$WORK/ferret9-tests"
fi

echo "==> Running guard.py adapter checks"
for agent in cursor claude antigravity codex hermes trae copilot qoder lingma codebuddy kimi; do
  python3 "$ROOT/scripts/check-guard.py" "$agent" "$ROOT/scripts/guard.py"
done
echo "ALL V2 TESTS PASSED"

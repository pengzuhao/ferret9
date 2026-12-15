#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VER="$(sed -n 's/.*static let version = "\([^"]*\)".*/\1/p' "$ROOT/Sources/Ferret9Core/Protocol/Paths.swift")"
test -n "$VER"

STAGE="$(mktemp -d /tmp/ferret9-pkg.XXXXXX)"
trap 'rm -rf "$STAGE"' EXIT
BIN="$STAGE/bin"

if [[ "${FERRET9_SKIP_TESTS:-0}" != "1" ]]; then
  bash "$ROOT/scripts/test.sh"
fi
bash "$ROOT/scripts/build.sh" "$BIN"

# Refresh local build/bin as well for convenient local scripts.
mkdir -p "$ROOT/build/bin"
cp "$BIN/ferret9d" "$BIN/ferret9-cli" "$BIN/Ferret9" "$ROOT/build/bin/"

APP="$STAGE/Ferret9.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/bin" "$STAGE/payload/usr/local/bin"
cp "$BIN/Ferret9" "$APP/Contents/MacOS/Ferret9"
cp "$BIN/ferret9d" "$APP/Contents/Resources/bin/ferret9d"
cp "$BIN/ferret9-cli" "$APP/Contents/Resources/bin/ferret9"
chmod 755 "$APP/Contents/MacOS/Ferret9" "$APP/Contents/Resources/bin/ferret9d" "$APP/Contents/Resources/bin/ferret9"

ICON_BUNDLE="$ROOT/packaging/AppIcon.icns"
ICON_PLIST=""
if [[ -f "$ICON_BUNDLE" ]]; then
  cp "$ICON_BUNDLE" "$APP/Contents/Resources/AppIcon.icns"
  ICON_PLIST=$'\n<key>CFBundleIconFile</key><string>AppIcon</string>'
fi
if [[ -f "$ROOT/packaging/menubar.png" ]]; then
  cp "$ROOT/packaging/menubar.png" "$APP/Contents/Resources/menubar.png"
fi

cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Ferret9</string>
<key>CFBundleIdentifier</key><string>com.ferret9.app</string>
<key>CFBundleName</key><string>Ferret9</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$VER</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><false/>
<key>LSBackgroundOnly</key><false/>
<key>NSBluetoothAlwaysUsageDescription</key><string>Ferret9 uses passive Bluetooth proximity detection for optional walk-away vault auto-lock.</string>
<key>NSPrincipalClass</key><string>NSApplication</string>${ICON_PLIST}
</dict></plist>
EOF

cp "$BIN/ferret9-cli" "$STAGE/payload/usr/local/bin/ferret9"
cp "$BIN/ferret9d" "$STAGE/payload/usr/local/bin/ferret9d"
chmod 755 "$STAGE/payload/usr/local/bin/ferret9" "$STAGE/payload/usr/local/bin/ferret9d"

SIGN_ID="${DEVELOPER_ID_APP:--}"
SIGN_ARGS=(--force --options runtime --sign "$SIGN_ID")
if [[ -n "${DEVELOPER_ID_APP:-}" ]]; then
  SIGN_ARGS+=(--timestamp)
fi
ENT_DAEMON="$ROOT/packaging/entitlements/ferret9d.entitlements"
ENT_APP="$ROOT/packaging/entitlements/Ferret9App.entitlements"
DAEMON_ENT_ARGS=()
APP_ENT_ARGS=()
[[ -f "$ENT_DAEMON" ]] && DAEMON_ENT_ARGS=(--entitlements "$ENT_DAEMON")
[[ -f "$ENT_APP" ]] && APP_ENT_ARGS=(--entitlements "$ENT_APP")

codesign "${SIGN_ARGS[@]}" --identifier com.ferret9.cli "$STAGE/payload/usr/local/bin/ferret9"
codesign "${SIGN_ARGS[@]}" "${DAEMON_ENT_ARGS[@]}" --identifier com.ferret9.daemon "$STAGE/payload/usr/local/bin/ferret9d"
codesign "${SIGN_ARGS[@]}" --identifier com.ferret9.cli "$APP/Contents/Resources/bin/ferret9"
codesign "${SIGN_ARGS[@]}" "${DAEMON_ENT_ARGS[@]}" --identifier com.ferret9.daemon "$APP/Contents/Resources/bin/ferret9d"
codesign "${SIGN_ARGS[@]}" "${APP_ENT_ARGS[@]}" --identifier com.ferret9.app "$APP"

mkdir -p "$STAGE/payload/Applications"
ditto "$APP" "$STAGE/payload/Applications/Ferret9.app"

OUT="${1:-/tmp/Ferret9-$VER.pkg}"
OUT_DIR="$(dirname "$OUT")"
mkdir -p "$OUT_DIR"

PKG_CMD=(pkgbuild --root "$STAGE/payload" --identifier com.ferret9.pkg --version "$VER" --install-location /)
if [[ -n "${DEVELOPER_ID_INSTALLER:-}" ]]; then
  PKG_CMD+=(--sign "$DEVELOPER_ID_INSTALLER")
fi
"${PKG_CMD[@]}" "$STAGE/root.pkg" >/dev/null

APP_DEST="$OUT_DIR/Ferret9.app"
ZIP_DEST="$OUT_DIR/Ferret9-$VER-macos.zip"
rm -rf "$APP_DEST" "$ZIP_DEST"
cp -R "$APP" "$APP_DEST"
mv "$STAGE/root.pkg" "$OUT"
ditto -c -k --keepParent "$APP_DEST" "$ZIP_DEST"

if [[ -n "${NOTARY_KEYCHAIN_PROFILE:-}" ]]; then
  echo "==> Submitting artifacts to Apple notarytool"
  xcrun notarytool submit "$ZIP_DEST" --keychain-profile "$NOTARY_KEYCHAIN_PROFILE" --wait
  xcrun notarytool submit "$OUT" --keychain-profile "$NOTARY_KEYCHAIN_PROFILE" --wait
  xcrun stapler staple "$APP_DEST"
  xcrun stapler staple "$OUT"
  rm -f "$ZIP_DEST"
  ditto -c -k --keepParent "$APP_DEST" "$ZIP_DEST"
fi

(
  cd "$OUT_DIR"
  shasum -a 256 "$(basename "$OUT")" "$(basename "$ZIP_DEST")" > SHA256SUMS.txt
)

echo "$OUT"
echo "$APP_DEST"
echo "$ZIP_DEST"
echo "$OUT_DIR/SHA256SUMS.txt"

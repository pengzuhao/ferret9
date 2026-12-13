#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VER="$(sed -n 's/.*static let version = "\([^"]*\)".*/\1/p' "$ROOT/Sources/Ferret9Core/Protocol/Paths.swift")"
test -n "$VER"

STAGE="$(mktemp -d /tmp/ferret9-pkg.XXXXXX)"
trap 'rm -rf "$STAGE"' EXIT
BIN="$STAGE/bin"

bash "$ROOT/scripts/test.sh"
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
<key>LSUIElement</key><false/>
<key>LSBackgroundOnly</key><false/>
<key>NSPrincipalClass</key><string>NSApplication</string>${ICON_PLIST}
</dict></plist>
EOF

cp "$BIN/ferret9-cli" "$STAGE/payload/usr/local/bin/ferret9"
cp "$BIN/ferret9d" "$STAGE/payload/usr/local/bin/ferret9d"
chmod 755 "$STAGE/payload/usr/local/bin/ferret9" "$STAGE/payload/usr/local/bin/ferret9d"

if [[ -n "${DEVELOPER_ID_APP:-}" ]]; then
  codesign --force --options runtime --timestamp --sign "$DEVELOPER_ID_APP" --identifier com.ferret9.cli "$STAGE/payload/usr/local/bin/ferret9"
  codesign --force --options runtime --timestamp --sign "$DEVELOPER_ID_APP" --identifier com.ferret9.daemon "$STAGE/payload/usr/local/bin/ferret9d"
  codesign --force --options runtime --timestamp --deep --sign "$DEVELOPER_ID_APP" "$APP"
fi

OUT="${1:-/tmp/Ferret9-$VER.pkg}"
PKG_CMD=(pkgbuild --root "$STAGE/payload" --identifier com.ferret9.pkg --version "$VER" --install-location /)
if [[ -n "${DEVELOPER_ID_INSTALLER:-}" ]]; then
  PKG_CMD+=(--sign "$DEVELOPER_ID_INSTALLER")
fi
"${PKG_CMD[@]}" "$STAGE/root.pkg" >/dev/null

APP_DEST="$(dirname "$OUT")/Ferret9.app"
rm -rf "$APP_DEST"
cp -R "$APP" "$APP_DEST"
mv "$STAGE/root.pkg" "$OUT"
echo "$OUT"
echo "$APP_DEST"

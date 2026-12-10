#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VER="$(sed -n 's/.*static let version = "\([^"]*\)".*/\1/p' "$ROOT/Sources/Ferret9Core/Protocol.swift")"
test -n "$VER"

STAGE="$(mktemp -d /tmp/ferret9-pkg.XXXXXX)"
trap 'rm -rf "$STAGE"' EXIT
BIN="$STAGE/bin"

bash "$ROOT/scripts/test.sh"
bash "$ROOT/scripts/build.sh" "$BIN"

APP="$STAGE/Ferret9.app"
mkdir -p "$APP/Contents/MacOS" "$STAGE/payload/usr/local/bin" "$STAGE/payload/Library/PrivilegedHelperTools" "$STAGE/payload/Library/LaunchDaemons" "$STAGE/scripts"
cp "$BIN/Ferret9" "$APP/Contents/MacOS/Ferret9"
chmod 755 "$APP/Contents/MacOS/Ferret9"

ICON_SRC="$ROOT/docs/app-icon.png"
ICON_BUNDLE="$ROOT/packaging/AppIcon.icns"
if [[ -f "$ICON_BUNDLE" ]]; then
  mkdir -p "$APP/Contents/Resources"
  cp "$ICON_BUNDLE" "$APP/Contents/Resources/AppIcon.icns"
  ICON_PLIST=$'\n<key>CFBundleIconFile</key><string>AppIcon</string>'
elif [[ -f "$ICON_SRC" ]]; then
  mkdir -p "$APP/Contents/Resources"
  ICONSET="$STAGE/AppIcon.iconset"
  rm -rf "$ICONSET"
  mkdir -p "$ICONSET"
  declare -a SIZES=(16 32 128 256 512)
  for size in "${SIZES[@]}"; do
    sips -z "$size" "$size" "$ICON_SRC" --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
    dbl=$((size * 2))
    if [[ "$size" -eq 512 ]]; then dbl=1024; fi
    sips -z "$dbl" "$dbl" "$ICON_SRC" --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
  done
  if iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns" 2>/dev/null; then
    ICON_PLIST=$'\n<key>CFBundleIconFile</key><string>AppIcon</string>'
  else
    ICON_PLIST=""
  fi
  rm -rf "$ICONSET"
else
  ICON_PLIST=""
fi
if [[ -f "$ROOT/packaging/menubar.png" ]]; then
  mkdir -p "$APP/Contents/Resources"
  cp "$ROOT/packaging/menubar.png" "$APP/Contents/Resources/menubar.png"
fi

cp "$BIN/ferret9-cli" "$STAGE/payload/usr/local/bin/ferret9"
cp "$BIN/ferret9-service" "$STAGE/payload/Library/PrivilegedHelperTools/ferret9-service"
chmod 755 "$STAGE/payload/usr/local/bin/ferret9" "$STAGE/payload/Library/PrivilegedHelperTools/ferret9-service"
cp "$ROOT/packaging/com.ferret9.service.plist" "$STAGE/payload/Library/LaunchDaemons/com.ferret9.service.plist"
cp "$ROOT/packaging/scripts/preinstall" "$ROOT/packaging/scripts/postinstall" "$STAGE/scripts/"
chmod 755 "$STAGE/scripts/preinstall" "$STAGE/scripts/postinstall"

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

# Optional codesigning when DEVELOPER_ID_APP / DEVELOPER_ID_INSTALLER are configured.
if [[ -n "${DEVELOPER_ID_APP:-}" ]]; then
  codesign --force --options runtime --timestamp --sign "$DEVELOPER_ID_APP" --identifier com.ferret9.cli "$STAGE/payload/usr/local/bin/ferret9"
  codesign --force --options runtime --timestamp --sign "$DEVELOPER_ID_APP" --identifier com.ferret9.service "$STAGE/payload/Library/PrivilegedHelperTools/ferret9-service"
  codesign --force --options runtime --timestamp --deep --sign "$DEVELOPER_ID_APP" "$APP"
fi

OUT="${1:-/tmp/Ferret9-$VER.pkg}"
PKG_CMD=(pkgbuild --root "$STAGE/payload" --scripts "$STAGE/scripts" --identifier com.ferret9.pkg --version "$VER" --install-location /)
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

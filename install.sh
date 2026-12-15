#!/bin/bash
# Ferret9 one-command installer for macOS 14+ (Universal 2: Apple Silicon & Intel).
# Usage:
#   curl -fsSL https://raw.githubusercontent.com/pengzuhao/ferret9/main/install.sh | bash
# Options / Env:
#   --skip-daemon         Install Ferret9.app + CLIs without starting ferret9d LaunchAgent
#   FERRET9_VERSION       Install a specific tag/version (e.g. v2.0.0) instead of latest
#   FERRET9_APP_DIR       Override app install dir (default: /Applications or ~/Applications)
#   FERRET9_BIN_DIR       Override CLI symlink dir (default: /usr/local/bin, /opt/homebrew/bin, or ~/.local/bin)
#   FERRET9_LOCAL_DIR     Install from an offline directory containing the zip & SHA256SUMS.txt
set -euo pipefail

REPO="${FERRET9_REPO:-pengzuhao/ferret9}"
SKIP_DAEMON=0
for arg in "$@"; do
  case "$arg" in
    --skip-daemon) SKIP_DAEMON=1 ;;
    -h|--help)
      sed -n '2,10p' "$0"
      exit 0
      ;;
    *)
      echo "Unknown argument: $arg" >&2
      exit 1
      ;;
  esac
done

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "Ferret9 supports macOS only." >&2
  exit 1
fi

OS_MAJOR="$(sw_vers -productVersion | awk -F. '{print $1}')"
if [[ -z "$OS_MAJOR" || "$OS_MAJOR" -lt 14 ]]; then
  echo "Ferret9 requires macOS 14.0 (Sonoma) or later (detected $(sw_vers -productVersion))." >&2
  exit 1
fi

TMP="$(mktemp -d /tmp/ferret9-install.XXXXXX)"
trap 'rm -rf "$TMP"' EXIT

resolve_version() {
  local raw="${FERRET9_VERSION:-}"
  if [[ -z "$raw" ]]; then
    if [[ -n "${FERRET9_LOCAL_DIR:-}" ]]; then
      echo "FERRET9_VERSION must be set when using FERRET9_LOCAL_DIR." >&2
      exit 1
    fi
    local api="https://api.github.com/repos/$REPO/releases/latest"
    raw="$(curl -fsSL "$api" | sed -n 's/.*"tag_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1 || true)"
    if [[ -z "$raw" ]]; then
      echo "No published release found at https://github.com/$REPO/releases." >&2
      echo "Check https://github.com/$REPO/releases or pass FERRET9_VERSION=v2.0.0 once released." >&2
      exit 1
    fi
  fi
  if [[ "$raw" == v* ]]; then
    TAG="$raw"
    VER="${raw#v}"
  else
    TAG="v$raw"
    VER="$raw"
  fi
}

resolve_version
ZIP_NAME="Ferret9-${VER}-macos.zip"
SUMS_NAME="SHA256SUMS.txt"

echo "==> Installing Ferret9 $TAG ($ZIP_NAME)"

if [[ -n "${FERRET9_LOCAL_DIR:-}" ]]; then
  cp "$FERRET9_LOCAL_DIR/$ZIP_NAME" "$TMP/$ZIP_NAME"
  cp "$FERRET9_LOCAL_DIR/$SUMS_NAME" "$TMP/$SUMS_NAME"
else
  BASE_URL="https://github.com/$REPO/releases/download/$TAG"
  curl -fsSL -o "$TMP/$ZIP_NAME" "$BASE_URL/$ZIP_NAME"
  curl -fsSL -o "$TMP/$SUMS_NAME" "$BASE_URL/$SUMS_NAME"
fi

echo "==> Verifying SHA-256 checksum"
EXPECTED_SHA="$(awk -v f="$ZIP_NAME" '$2 == f || $2 == "*" f { print $1; exit }' "$TMP/$SUMS_NAME")"
if [[ -z "$EXPECTED_SHA" ]]; then
  echo "Checksum entry for $ZIP_NAME not found in $SUMS_NAME." >&2
  exit 1
fi
ACTUAL_SHA="$(shasum -a 256 "$TMP/$ZIP_NAME" | awk '{print $1}')"
if [[ "$ACTUAL_SHA" != "$EXPECTED_SHA" ]]; then
  echo "SHA-256 mismatch for $ZIP_NAME (expected $EXPECTED_SHA, got $ACTUAL_SHA)." >&2
  exit 1
fi

echo "==> Extracting Ferret9.app"
mkdir -p "$TMP/unpack"
ditto -x -k "$TMP/$ZIP_NAME" "$TMP/unpack"
APP_SRC="$TMP/unpack/Ferret9.app"
if [[ ! -d "$APP_SRC" ]]; then
  echo "Archive did not contain Ferret9.app." >&2
  exit 1
fi
xattr -dr com.apple.quarantine "$APP_SRC" >/dev/null 2>&1 || true

pick_app_dir() {
  if [[ -n "${FERRET9_APP_DIR:-}" ]]; then
    echo "$FERRET9_APP_DIR"
    return
  fi
  if [[ -w "/Applications" ]] && { [[ ! -e "/Applications/Ferret9.app" ]] || [[ -w "/Applications/Ferret9.app" ]]; }; then
    echo "/Applications"
  else
    echo "$HOME/Applications"
  fi
}

pick_bin_dir() {
  if [[ -n "${FERRET9_BIN_DIR:-}" ]]; then
    echo "$FERRET9_BIN_DIR"
    return
  fi
  for cand in "/usr/local/bin" "/opt/homebrew/bin"; do
    if [[ -d "$cand" && -w "$cand" ]]; then
      echo "$cand"
      return
    fi
  done
  echo "$HOME/.local/bin"
}

APP_DIR="$(pick_app_dir)"
BIN_DIR="$(pick_bin_dir)"
mkdir -p "$APP_DIR" "$BIN_DIR"

APP_DEST="$APP_DIR/Ferret9.app"
echo "==> Installing app to $APP_DEST"
rm -rf "$APP_DEST"
ditto "$APP_SRC" "$APP_DEST"

echo "==> Linking CLIs into $BIN_DIR"
ln -sf "$APP_DEST/Contents/Resources/bin/ferret9" "$BIN_DIR/ferret9"
ln -sf "$APP_DEST/Contents/Resources/bin/ferret9d" "$BIN_DIR/ferret9d"
chmod 755 "$APP_DEST/Contents/MacOS/Ferret9" \
  "$APP_DEST/Contents/Resources/bin/ferret9" \
  "$APP_DEST/Contents/Resources/bin/ferret9d"

if [[ "$SKIP_DAEMON" -eq 0 ]]; then
  echo "==> Starting user LaunchAgent (ferret9d)"
  "$BIN_DIR/ferret9" daemon install
  "$BIN_DIR/ferret9" doctor || true
fi

echo ""
echo "Ferret9 $TAG installed!"
echo "  App : $APP_DEST"
echo "  CLI : $BIN_DIR/ferret9"
case ":$PATH:" in
  *":$BIN_DIR:"*) ;;
  *)
    echo ""
    echo "Note: $BIN_DIR is not in your PATH. Add it with:"
    echo "  export PATH=\"$BIN_DIR:\$PATH\""
    ;;
esac
echo ""
echo "Next step: open \"$APP_DEST\""

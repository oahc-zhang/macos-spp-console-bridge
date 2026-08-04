#!/bin/zsh
set -euo pipefail

PROJECT_DIR="${0:A:h:h}"
APP_DIR="$PROJECT_DIR/build/SPP Console Bridge.app"
EXECUTABLE="$APP_DIR/Contents/MacOS/SPPConsoleBridge"
ZIP_PATH="$PROJECT_DIR/build/SPP-Console-Bridge-v0.1.0-macOS.zip"

/usr/bin/plutil -lint "$PROJECT_DIR/Info.plist"
/usr/bin/xattr -cr "$APP_DIR"
/usr/bin/xattr -d com.apple.FinderInfo "$APP_DIR" 2>/dev/null || true
/usr/bin/codesign --verify --deep --strict --verbose=2 "$APP_DIR"
/usr/bin/lipo "$EXECUTABLE" -verify_arch arm64 x86_64
/usr/bin/unzip -t "$ZIP_PATH"

if /usr/bin/unzip -Z1 "$ZIP_PATH" | /usr/bin/grep -Eq '(^|/)(\._|__MACOSX)'; then
  echo "Release ZIP contains AppleDouble metadata." >&2
  exit 1
fi

if /usr/bin/grep -ERn \
  --exclude-dir=build \
  --exclude-dir=.git \
  --exclude='check-release.sh' \
  --exclude='*.png' \
  --exclude='*.jpg' \
  '/Users/|([[:xdigit:]]{2}:){5}[[:xdigit:]]{2}' \
  "$PROJECT_DIR"; then
  echo "Possible personal path or hard-coded Bluetooth address found." >&2
  exit 1
fi

echo "Release checks passed."

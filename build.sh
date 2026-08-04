#!/bin/zsh
set -euo pipefail

PROJECT_DIR="${0:A:h}"
BUILD_DIR="$PROJECT_DIR/build"
APP_DIR="$BUILD_DIR/SPP Console Bridge.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
MODULE_CACHE_DIR="$BUILD_DIR/module-cache"
ICON_SOURCE="$PROJECT_DIR/assets/AppIcon.png"
ICON_WORK_DIR="$BUILD_DIR/AppIcon.tiffset"
ZIP_PATH="$BUILD_DIR/SPP-Console-Bridge-v0.1.0-macOS.zip"

/bin/rm -rf "$APP_DIR"
/bin/rm -rf "$ICON_WORK_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR" "$MODULE_CACHE_DIR" "$ICON_WORK_DIR"

# Build the complete macOS icon resource from the selected 1024 x 1024 master.
/usr/bin/sips -s format tiff -z 16 16 "$ICON_SOURCE" --out "$ICON_WORK_DIR/icon-16.tiff" >/dev/null
/usr/bin/sips -s format tiff -z 32 32 "$ICON_SOURCE" --out "$ICON_WORK_DIR/icon-32.tiff" >/dev/null
/usr/bin/sips -s format tiff -z 48 48 "$ICON_SOURCE" --out "$ICON_WORK_DIR/icon-48.tiff" >/dev/null
/usr/bin/sips -s format tiff -z 128 128 "$ICON_SOURCE" --out "$ICON_WORK_DIR/icon-128.tiff" >/dev/null
/usr/bin/sips -s format tiff -z 256 256 "$ICON_SOURCE" --out "$ICON_WORK_DIR/icon-256.tiff" >/dev/null
/usr/bin/sips -s format tiff -z 512 512 "$ICON_SOURCE" --out "$ICON_WORK_DIR/icon-512.tiff" >/dev/null
/usr/bin/sips -s format tiff -z 1024 1024 "$ICON_SOURCE" --out "$ICON_WORK_DIR/icon-1024.tiff" >/dev/null
/usr/bin/tiffutil -cat \
  "$ICON_WORK_DIR/icon-16.tiff" \
  "$ICON_WORK_DIR/icon-32.tiff" \
  "$ICON_WORK_DIR/icon-48.tiff" \
  "$ICON_WORK_DIR/icon-128.tiff" \
  "$ICON_WORK_DIR/icon-256.tiff" \
  "$ICON_WORK_DIR/icon-512.tiff" \
  "$ICON_WORK_DIR/icon-1024.tiff" \
  -out "$ICON_WORK_DIR/AppIcon.tiff" >/dev/null
/usr/bin/tiff2icns "$ICON_WORK_DIR/AppIcon.tiff" "$RESOURCES_DIR/AppIcon.icns"

/usr/bin/clang \
  -fobjc-arc \
  -fmodules \
  -fmodules-cache-path="$MODULE_CACHE_DIR" \
  -arch arm64 \
  -arch x86_64 \
  -mmacosx-version-min=13.0 \
  -Wall -Wextra \
  -framework Cocoa \
  -framework IOBluetooth \
  "$PROJECT_DIR/src/main.m" \
  -o "$MACOS_DIR/SPPConsoleBridge"

/bin/cp "$PROJECT_DIR/Info.plist" "$CONTENTS_DIR/Info.plist"
/usr/bin/xattr -cr "$APP_DIR"
/usr/bin/xattr -d com.apple.FinderInfo "$APP_DIR" 2>/dev/null || true
if ! /usr/bin/codesign --force --deep --sign - "$APP_DIR"; then
  /usr/bin/xattr -cr "$APP_DIR"
  /usr/bin/xattr -d com.apple.FinderInfo "$APP_DIR" 2>/dev/null || true
  /usr/bin/codesign --force --deep --sign - "$APP_DIR"
fi
/usr/bin/xattr -cr "$APP_DIR"
/usr/bin/xattr -d com.apple.FinderInfo "$APP_DIR" 2>/dev/null || true
/bin/rm -f "$ZIP_PATH"
/usr/bin/ditto -c -k --keepParent --norsrc --noextattr --noqtn --noacl "$APP_DIR" "$ZIP_PATH"

echo "$APP_DIR"
echo "$ZIP_PATH"

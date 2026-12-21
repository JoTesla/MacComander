#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

APP_NAME="MacComander"
APP_VERSION="${APP_VERSION:-1.3.3}"
APP_BUILD="${APP_BUILD:-1}"
CODESIGN_IDENTITY="${CODESIGN_IDENTITY:--}"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/${APP_NAME}.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
TMP_DIR="$ROOT_DIR/tmp"
ICONSET_DIR="$TMP_DIR/icon.iconset"
BASE_PNG="$TMP_DIR/AppIcon-1024.png"

mkdir -p "$TMP_DIR" "$DIST_DIR"
rm -rf "$APP_BUNDLE" "$ICONSET_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR" "$ICONSET_DIR"

echo "Сборка релизного бинарника SwiftPM..."
swift build -c release

echo "Генерация иконки приложения..."
swift scripts/generate_icon.swift "$BASE_PNG"

for sz in 16 32 128 256 512; do
    sips -z "$sz" "$sz" "$BASE_PNG" --out "$ICONSET_DIR/icon_${sz}x${sz}.png" > "$TMP_DIR/sips_${sz}.log" 2>&1
    dbl=$((sz * 2))
    sips -z "$dbl" "$dbl" "$BASE_PNG" --out "$ICONSET_DIR/icon_${sz}x${sz}@2x.png" > "$TMP_DIR/sips_${sz}@2x.log" 2>&1
done

iconutil -c icns "$ICONSET_DIR" -o "$RESOURCES_DIR/AppIcon.icns"

BIN_PATH="$ROOT_DIR/.build/release/$APP_NAME"
cp "$BIN_PATH" "$MACOS_DIR/$APP_NAME"
chmod +x "$MACOS_DIR/$APP_NAME"

if [ -d "$ROOT_DIR/Sources/CoreModels/Resources/Languages" ]; then
    rm -rf "$RESOURCES_DIR/Languages"
    cp -R "$ROOT_DIR/Sources/CoreModels/Resources/Languages" "$RESOURCES_DIR/Languages"
fi
if [ -d "$ROOT_DIR/.build/release/MacComander_CoreModels.bundle" ]; then
    rm -rf "$RESOURCES_DIR/MacComander_CoreModels.bundle"
    cp -R "$ROOT_DIR/.build/release/MacComander_CoreModels.bundle" "$RESOURCES_DIR/MacComander_CoreModels.bundle"
fi

cat > "$CONTENTS_DIR/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>ru</string>
    <key>CFBundleExecutable</key>
    <string>MacComander</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.maccomander.app</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>MacComander</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${APP_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${APP_BUILD}</string>
    <key>LSMinimumSystemVersion</key>
    <string>15.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>NSUserNotificationAlertStyle</key>
    <string>banner</string>
</dict>
</plist>
PLIST

echo "Подпись бандла ($CODESIGN_IDENTITY)..."
codesign --force --deep -s "$CODESIGN_IDENTITY" "$APP_BUNDLE"
codesign --verify --deep --strict "$APP_BUNDLE"

echo "Готово: $APP_BUNDLE"

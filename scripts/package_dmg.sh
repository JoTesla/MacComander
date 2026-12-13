#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

APP_NAME="MacCommander"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/${APP_NAME}.app"
DMG_PATH="$DIST_DIR/${APP_NAME}.dmg"
STAGE_DIR="$ROOT_DIR/tmp/dmg-stage"

if [[ ! -d "$APP_BUNDLE" ]]; then
    echo "Бандл $APP_BUNDLE не найден. Сначала выполните ./scripts/build_app.sh" >&2
    exit 1
fi

rm -rf "$STAGE_DIR" "$DMG_PATH"
mkdir -p "$STAGE_DIR" "$ROOT_DIR/tmp"

cp -R "$APP_BUNDLE" "$STAGE_DIR/"
ln -s /Applications "$STAGE_DIR/Applications"

echo "Создание образа $DMG_PATH..."
hdiutil create \
    -volname "$APP_NAME" \
    -srcfolder "$STAGE_DIR" \
    -ov \
    -format UDZO \
    "$DMG_PATH" > "$ROOT_DIR/tmp/hdiutil.log" 2>&1

rm -rf "$STAGE_DIR"
echo "Готово: $DMG_PATH"

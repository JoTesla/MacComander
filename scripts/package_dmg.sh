#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

APP_NAME="MacComander"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/${APP_NAME}.app"
DMG_PATH="$DIST_DIR/${APP_NAME}.dmg"
STAGE_DIR="$ROOT_DIR/tmp/dmg-stage"
RW_DMG="$ROOT_DIR/tmp/${APP_NAME}-rw.dmg"
BG_SRC="$ROOT_DIR/docs/dmg-background.jpeg"

if [[ ! -d "$APP_BUNDLE" ]]; then
    echo "Бандл $APP_BUNDLE не найден. Сначала выполните ./scripts/build_app.sh" >&2
    exit 1
fi

if [[ -d "/Volumes/$APP_NAME" ]]; then
    hdiutil detach "/Volumes/$APP_NAME" -force > "$ROOT_DIR/tmp/hdiutil_pre_detach.log" 2>&1 || true
fi

rm -rf "$STAGE_DIR" "$DMG_PATH" "$RW_DMG" "$DIST_DIR"/${APP_NAME}-*.dmg "$DIST_DIR/SHA256SUMS.txt"
mkdir -p "$STAGE_DIR" "$ROOT_DIR/tmp"

cp -R "$APP_BUNDLE" "$STAGE_DIR/"
ln -s /Applications "$STAGE_DIR/Applications"

if [[ -f "$BG_SRC" ]]; then
    echo "Подготовка HiDPI-фона установщика DMG..."
    mkdir -p "$STAGE_DIR/.background"
    sips -z 500 800 -s format png -s dpiWidth 72 -s dpiHeight 72 "$BG_SRC" \
        --out "$ROOT_DIR/tmp/dmg-bg-1x.png" > "$ROOT_DIR/tmp/sips_dmg_1x.log" 2>&1
    sips -z 1000 1600 -s format png -s dpiWidth 144 -s dpiHeight 144 "$BG_SRC" \
        --out "$ROOT_DIR/tmp/dmg-bg-2x.png" > "$ROOT_DIR/tmp/sips_dmg_2x.log" 2>&1
    tiffutil -cathidpicheck \
        "$ROOT_DIR/tmp/dmg-bg-1x.png" \
        "$ROOT_DIR/tmp/dmg-bg-2x.png" \
        -out "$STAGE_DIR/.background/background.tiff" > "$ROOT_DIR/tmp/tiffutil_dmg.log" 2>&1

    echo "Создание временного образа $RW_DMG..."
    hdiutil create \
        -volname "$APP_NAME" \
        -srcfolder "$STAGE_DIR" \
        -ov \
        -format UDRW \
        -fs HFS+ \
        "$RW_DMG" > "$ROOT_DIR/tmp/hdiutil_create_rw.log" 2>&1

    hdiutil attach -readwrite -noverify -noautoopen -nobrowse "$RW_DMG" > "$ROOT_DIR/tmp/hdiutil_attach.log" 2>&1
    DEVICE="$(grep '^/dev/disk' "$ROOT_DIR/tmp/hdiutil_attach.log" | head -n 1 | awk '{print $1}')"
    MOUNT_POINT="$(grep '/Volumes/' "$ROOT_DIR/tmp/hdiutil_attach.log" | tail -n 1 | sed -E 's/^.*(\/Volumes\/.*)$/\1/')"

    chflags hidden "$MOUNT_POINT/.background" || true

    echo "Генерация .DS_Store с фоном и позициями иконок..."
    swift "$ROOT_DIR/scripts/generate_dmg_dsstore.swift" \
        "$MOUNT_POINT" \
        "$MOUNT_POINT/.background/background.tiff" > "$ROOT_DIR/tmp/dmg_dsstore.log" 2>&1

    sync
    sleep 1

    if [[ ! -s "$MOUNT_POINT/.DS_Store" ]]; then
        echo "Ошибка: не создан .DS_Store для оформления DMG" >&2
        hdiutil detach "$DEVICE" -force > "$ROOT_DIR/tmp/hdiutil_detach_err.log" 2>&1 || true
        exit 1
    fi

    if ! hdiutil detach "$DEVICE" > "$ROOT_DIR/tmp/hdiutil_detach.log" 2>&1; then
        sleep 2
        hdiutil detach "$DEVICE" -force > "$ROOT_DIR/tmp/hdiutil_detach_force.log" 2>&1
    fi

    echo "Сжатие финального образа $DMG_PATH..."
    hdiutil convert "$RW_DMG" -format UDZO -imagekey zlib-level=9 -o "$DMG_PATH" > "$ROOT_DIR/tmp/hdiutil_convert.log" 2>&1
    rm -rf "$RW_DMG"
else
    echo "Создание образа $DMG_PATH без фонового изображения..."
    hdiutil create \
        -volname "$APP_NAME" \
        -srcfolder "$STAGE_DIR" \
        -ov \
        -format UDZO \
        "$DMG_PATH" > "$ROOT_DIR/tmp/hdiutil.log" 2>&1
fi

rm -rf "$STAGE_DIR" "$ROOT_DIR/tmp/dmg-bg-1x.png" "$ROOT_DIR/tmp/dmg-bg-2x.png"
(cd "$DIST_DIR" && shasum -a 256 "${APP_NAME}.dmg" > SHA256SUMS.txt)
echo "Готово: $DMG_PATH"

#!/bin/bash
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "$0")" && pwd)"
BUILD="$ROOT/build"
APP="$BUILD/Overcooked 2 Controller Fix.app"
ICONSET="$BUILD/AppIcon.iconset"
SDK="$(xcrun --show-sdk-path)"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$ICONSET"
cp "$ROOT/Info.plist" "$APP/Contents/Info.plist"

for SIZE in 16 32 128 256 512; do
    sips -z "$SIZE" "$SIZE" "$ROOT/Resources/AppIcon.png" \
        --out "$ICONSET/icon_${SIZE}x${SIZE}.png" >/dev/null
    DOUBLE=$((SIZE * 2))
    sips -z "$DOUBLE" "$DOUBLE" "$ROOT/Resources/AppIcon.png" \
        --out "$ICONSET/icon_${SIZE}x${SIZE}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

SOURCES=(
    "$ROOT/Sources/AssemblyPatch.swift"
    "$ROOT/Sources/PatchStore.swift"
    "$ROOT/Sources/App.swift"
)

xcrun swiftc -swift-version 5 -parse-as-library -O \
    -sdk "$SDK" -target arm64-apple-macos12.0 \
    "${SOURCES[@]}" -o "$APP/Contents/MacOS/ControllerFix"
codesign --force --sign - --timestamp=none "$APP"
echo "Built: $APP"

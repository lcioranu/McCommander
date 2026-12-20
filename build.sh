#!/bin/bash
# Builds build/McCommander.app. Usage: ./build.sh [--open | --install]
set -euo pipefail
cd "$(dirname "$0")"

APP=build/McCommander.app
swift build -c release --arch arm64 --arch x86_64 2>/dev/null || swift build -c release
BIN=$(swift build -c release --show-bin-path 2>/dev/null)
[ -x "$BIN/McCommander" ] || BIN=.build/apple/Products/Release
[ -x "$BIN/McCommander" ] || BIN=.build/release

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/McCommander" "$APP/Contents/MacOS/McCommander"
cp App/Info.plist "$APP/Contents/Info.plist"

COMMIT=$(git rev-parse --short HEAD 2>/dev/null || echo "none")
/usr/libexec/PlistBuddy -c "Set :GitCommit $COMMIT" "$APP/Contents/Info.plist"

if [ ! -f App/AppIcon.icns ]; then
    TMP=$(mktemp -d)
    swift scripts/make-icon.swift "$TMP/AppIcon.iconset"
    iconutil -c icns "$TMP/AppIcon.iconset" -o App/AppIcon.icns
    rm -rf "$TMP"
fi
cp App/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp -R Plugins "$APP/Contents/Resources/Plugins"
# Files the app reads at run time, such as the draw.io viewer for diagram previews.
cp App/Resources/*.js App/Resources/THIRD-PARTY.md "$APP/Contents/Resources/"
find "$APP/Contents/Resources/Plugins" -name "__pycache__" -prune -exec rm -rf {} +

# Signed with the Developer ID certificate when the keychain has one (needed for notarisation),
# otherwise for local use only.
IDENTITY=$(security find-identity -v -p codesigning 2>/dev/null | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' | head -1)
if [ -n "$IDENTITY" ]; then
    codesign --force --options runtime --timestamp --sign "$IDENTITY" "$APP"
    SIGNED="signed: $IDENTITY"
else
    codesign --force --sign - "$APP" >/dev/null 2>&1
    SIGNED="signed for local use only"
fi
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" App/Info.plist)
echo "Built $APP (version $VERSION, commit $COMMIT, $SIGNED)"

case "${1:-}" in
    --open) open "$APP" ;;
    --install)
        rm -rf /Applications/McCommander.app
        cp -R "$APP" /Applications/McCommander.app
        echo "Installed /Applications/McCommander.app" ;;
esac

#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CONFIG="release"
INSTALL_DIR=""
PIN_DOCK=0
ICON="graphite"
VERSION="1.0.0"

usage() {
    cat <<USAGE
Usage: scripts/build-app.sh [options]
  --debug              Build the debug configuration
  --install [dir]      Copy Hexonetes.app into dir (default /Applications)
  --dock               Pin the installed app to the Dock (requires --install)
  --icon <style>       Default bundle icon (graphite, saturn, prism, lighthouse, … see IconStyle)
  --version <x.y.z>    Bundle version (default ${VERSION})
USAGE
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --debug) CONFIG="debug" ;;
        --install)
            if [[ $# -gt 1 && "${2:0:2}" != "--" ]]; then INSTALL_DIR="$2"; shift; else INSTALL_DIR="/Applications"; fi ;;
        --dock) PIN_DOCK=1 ;;
        --icon) ICON="$2"; shift ;;
        --version) VERSION="$2"; shift ;;
        -h|--help) usage; exit 0 ;;
        *) echo "unknown option: $1" >&2; usage; exit 64 ;;
    esac
    shift
done

[[ "$(uname -m)" == "arm64" ]] || echo "warning: building on $(uname -m); the app targets Apple silicon (arm64)" >&2

cd "$ROOT"
echo "==> Building Hexonetes ($CONFIG, arm64)"
swift build -c "$CONFIG" --arch arm64 --product Hexonetes
swift build -c "$CONFIG" --arch arm64 --product IconGen
BIN_DIR="$(swift build -c "$CONFIG" --arch arm64 --show-bin-path)"

WORK="$ROOT/.build/app"
APP="$ROOT/build/Hexonetes.app"
rm -rf "$WORK" "$APP"
mkdir -p "$WORK" "$APP/Contents/MacOS" "$APP/Contents/Resources/Icons"

echo "==> Rendering app icons (default: $ICON)"
"$BIN_DIR/IconGen" "$WORK/icons" "$ICON"
iconutil -c icns "$WORK/icons/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"
cp "$WORK"/icons/AppIcon-*.png "$APP/Contents/Resources/Icons/"

echo "==> Assembling bundle"
cp "$BIN_DIR/Hexonetes" "$APP/Contents/MacOS/Hexonetes"
BUILD_NUMBER="$(date +%Y%m%d%H%M)"
sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD_NUMBER/" -e "s/__ICON__/$ICON/" "$ROOT/Support/Info.plist" > "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"

echo "==> Signing (ad-hoc)"
codesign --force --sign - --timestamp=none "$APP"
codesign --verify --strict "$APP"
lipo -archs "$APP/Contents/MacOS/Hexonetes"

if [[ -n "$INSTALL_DIR" ]]; then
    TARGET="$INSTALL_DIR/Hexonetes.app"
    echo "==> Installing to $TARGET"
    if pgrep -x Hexonetes >/dev/null; then
        osascript -e 'tell application "Hexonetes" to quit' >/dev/null 2>&1 || true
        sleep 1
    fi
    rm -rf "$TARGET"
    ditto "$APP" "$TARGET"
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$TARGET" >/dev/null 2>&1 || true
    if [[ "$PIN_DOCK" == "1" ]]; then
        URL="file://${TARGET// /%20}/"
        if defaults read com.apple.dock persistent-apps 2>/dev/null | grep -q "$URL"; then
            echo "==> Already pinned in Dock"
        else
            echo "==> Pinning to Dock"
            defaults write com.apple.dock persistent-apps -array-add "<dict><key>tile-data</key><dict><key>file-data</key><dict><key>_CFURLString</key><string>$URL</string><key>_CFURLStringType</key><integer>15</integer></dict></dict></dict>"
            killall Dock
        fi
    fi
    echo "==> Done: open \"$TARGET\""
else
    echo "==> Done: open \"$APP\""
fi

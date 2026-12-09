#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
LAUNCH=true
APP_PATH="$HOME/Applications/SFMBar.app"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --no-launch)
      LAUNCH=false
      shift
      ;;
    -h|--help)
      echo "Usage: $0 [--no-launch] [output_app_path]"
      exit 0
      ;;
    *)
      APP_PATH="$1"
      shift
      ;;
  esac
done

mkdir -p "$APP_PATH/Contents/MacOS" "$APP_PATH/Contents/Resources"

cp "$ROOT_DIR/Resources/Info.plist" "$APP_PATH/Contents/Info.plist"
cp "$ROOT_DIR/Resources/AppIcon.icns" "$APP_PATH/Contents/Resources/AppIcon.icns"
cp "$ROOT_DIR/Scripts/install_daemon.sh" "$APP_PATH/Contents/Resources/install_daemon.sh"
cp "$ROOT_DIR/Scripts/uninstall_daemon.sh" "$APP_PATH/Contents/Resources/uninstall_daemon.sh"
chmod +x "$APP_PATH/Contents/Resources/install_daemon.sh" "$APP_PATH/Contents/Resources/uninstall_daemon.sh"

if [[ "$LAUNCH" == "true" ]]; then
  pkill -x SFMBar 2>/dev/null || true
  sleep 0.3
fi

swiftc -O -swift-version 5 -framework Cocoa -framework UniformTypeIdentifiers -framework Network -framework UserNotifications \
  "$ROOT_DIR/Sources"/*.swift \
  -o "$APP_PATH/Contents/MacOS/SFMBar"

SIGN_ID="${SIGN_IDENTITY:-SFMBar Local Signing}"
if security find-identity -p codesigning 2>/dev/null | grep -q "$SIGN_ID"; then
  codesign --force --deep --sign "$SIGN_ID" "$APP_PATH"
else
  codesign --force --deep --sign - "$APP_PATH"
fi

touch "$APP_PATH"
if [[ "$LAUNCH" == "true" ]]; then
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP_PATH"
  open -a "$APP_PATH"
  echo "Built and launched: $APP_PATH"
else
  echo "Built: $APP_PATH"
fi

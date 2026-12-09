#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
LAUNCH=true
UNIVERSAL=false
APP_PATH="$HOME/Applications/SFMBar.app"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --no-launch)
      LAUNCH=false
      shift
      ;;
    --universal)
      UNIVERSAL=true
      shift
      ;;
    -h|--help)
      echo "Usage: $0 [--no-launch] [--universal] [output_app_path]"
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

BUNDLE_SB="${SING_BOX_BUNDLE_PATH:-$ROOT_DIR/Resources/sing-box}"
if [[ -f "$BUNDLE_SB" ]]; then
  cp -f "$BUNDLE_SB" "$APP_PATH/Contents/Resources/sing-box"
  chmod +x "$APP_PATH/Contents/Resources/sing-box"
fi

if [[ -d "$ROOT_DIR/Resources/rule-sets" ]]; then
  mkdir -p "$APP_PATH/Contents/Resources/rule-sets"
  cp -f "$ROOT_DIR/Resources/rule-sets"/*.srs "$APP_PATH/Contents/Resources/rule-sets/" 2>/dev/null || true
fi

if [[ "$LAUNCH" == "true" ]]; then
  pkill -x SFMBar 2>/dev/null || true
  sleep 0.3
fi

SWIFT_FLAGS=(
  -O
  -swift-version 5
  -framework Cocoa
  -framework Carbon
  -framework UniformTypeIdentifiers
  -framework Network
  -framework UserNotifications
)

if [[ "$UNIVERSAL" == "true" ]]; then
  TMP_DIR="$(mktemp -d)"
  trap 'rm -rf "$TMP_DIR"' EXIT
  swiftc "${SWIFT_FLAGS[@]}" -target arm64-apple-macos13.0 \
    "$ROOT_DIR/Sources"/*.swift \
    -o "$TMP_DIR/SFMBar-arm64"
  swiftc "${SWIFT_FLAGS[@]}" -target x86_64-apple-macos13.0 \
    "$ROOT_DIR/Sources"/*.swift \
    -o "$TMP_DIR/SFMBar-x86_64"
  lipo -create \
    "$TMP_DIR/SFMBar-arm64" \
    "$TMP_DIR/SFMBar-x86_64" \
    -output "$APP_PATH/Contents/MacOS/SFMBar"
else
  swiftc "${SWIFT_FLAGS[@]}" \
    "$ROOT_DIR/Sources"/*.swift \
    -o "$APP_PATH/Contents/MacOS/SFMBar"
fi

SIGN_ID="${SIGN_IDENTITY:-SFMBar Local Signing}"
if [[ -n "$SIGN_ID" ]] && security find-identity -p codesigning 2>/dev/null | grep -q "$SIGN_ID"; then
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

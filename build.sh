#!/bin/zsh
# Builds, signs and (optionally) installs ClockMenu.app.
#   ./build.sh            -> build/ClockMenu.app
#   ./build.sh install    -> also copies to /Applications and launches it
set -euo pipefail
cd "$(dirname "$0")"

APP=build/ClockMenu.app
IDENTITY="${SIGN_IDENTITY:-Developer ID Application: Christoph Kolbicz (LPYXN7JAC8)}"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp Info.plist "$APP/Contents/Info.plist"
cp -R Resources "$APP/Contents/Resources"

xcrun swiftc -O -parse-as-library \
  -target arm64-apple-macos14 \
  Sources/*.swift -o build/ClockMenu-arm64
xcrun swiftc -O -parse-as-library \
  -target x86_64-apple-macos14 \
  Sources/*.swift -o build/ClockMenu-x86_64
lipo -create build/ClockMenu-arm64 build/ClockMenu-x86_64 -output "$APP/Contents/MacOS/ClockMenu"
rm build/ClockMenu-arm64 build/ClockMenu-x86_64

codesign --force --options runtime --timestamp --sign "$IDENTITY" "$APP"
codesign --verify --strict --verbose=2 "$APP"
echo "Built $APP"

if [[ "${1:-}" == "install" ]]; then
  # killall rather than pkill: pkill's regex matching fails under some locales.
  killall ClockMenu 2>/dev/null || true
  while pgrep -qx ClockMenu 2>/dev/null; do sleep 0.2; done
  rm -rf /Applications/ClockMenu.app
  cp -R "$APP" /Applications/
  open /Applications/ClockMenu.app
  echo "Installed and launched /Applications/ClockMenu.app"
fi

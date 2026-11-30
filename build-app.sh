#!/bin/bash
# Builds Nadeef.app next to this script.
#   ./build-app.sh             build
#   ./build-app.sh --install   build and copy to /Applications
#   ./build-app.sh --zip       build and pack Nadeef.zip (for a GitHub release)
# Env: SIGN_IDENTITY="Developer ID Application: ..." to pick a certificate.
set -euo pipefail
cd "$(dirname "$0")"

VERSION="1.0.0"
APP="Nadeef.app"

swift build -c release
BIN="$(swift build -c release --show-bin-path)/Nadeef"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Nadeef"
cp cleanup-caches.sh "$APP/Contents/Resources/cleanup-caches.sh"
cp assets/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Nadeef</string>
  <key>CFBundleDisplayName</key><string>Nadeef</string>
  <key>CFBundleIdentifier</key><string>com.nadeef.app</string>
  <key>CFBundleExecutable</key><string>Nadeef</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>CFBundleDevelopmentRegion</key><string>ar</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSHumanReadableCopyright</key><string>Nadeef — منظّف الماك</string>
  <key>NSAppleEventsUsageDescription</key><string>عشان نفرّغ سلة المهملات عن طريق Finder.</string>
</dict>
</plist>
PLIST

# Sign with a real certificate when there is one: macOS then remembers the permissions you gave
# (Downloads, Documents, Full Disk Access...) across rebuilds. An ad-hoc signature changes on every
# build, so macOS treats each build as a new app and asks again.
IDENTITY="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning 2>/dev/null \
  | awk -F'"' '/Developer ID Application|Apple Development/ {print $2; exit}')}"
if [[ -n "$IDENTITY" ]]; then
  codesign --force --options runtime --sign "$IDENTITY" "$APP" >/dev/null
  echo "Signed with: $IDENTITY"
else
  codesign --force --sign - "$APP" >/dev/null
  echo "Signed ad-hoc (no certificate found) — macOS will ask for permissions again after each rebuild"
fi
echo "Built: $(pwd)/$APP"

case "${1:-}" in
  --install)
    rm -rf "/Applications/$APP"
    cp -R "$APP" /Applications/
    echo "Installed: /Applications/$APP"
    ;;
  --zip)
    rm -f Nadeef.zip
    ditto -c -k --keepParent "$APP" Nadeef.zip
    echo "Packed: $(pwd)/Nadeef.zip"
    ;;
esac

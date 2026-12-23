#!/bin/bash
# Builds a release "RAYS.app" into dist/ with SwiftPM only, then signs it: ad hoc by default, or with a
# Developer ID and the hardened runtime when RAYS_SIGN_IDENTITY is set (release workflow, ready to notarize).
# No network access, no system configuration changes, no external build tooling.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

APP_NAME="RAYS"
BUNDLE_ID="io.github.gasparoff.rays"
# Release builds pass RAYS_VERSION (e.g. from the git tag); local builds keep the last version.
VERSION="${RAYS_VERSION:-1.5.5}"
BUILD_NUMBER="${RAYS_BUILD_NUMBER:-$(date +%Y%m%d%H%M)}"
# "Developer ID Application: Name (TEAMID)" from the keychain, or empty for an ad hoc signature.
SIGN_IDENTITY="${RAYS_SIGN_IDENTITY:-}"
# The rekordbox beat source reads rekordbox's memory: the app is signed with this entitlement.
APP_ENTITLEMENTS="$ROOT/Scripts/entitlements/rays.entitlements"
DIST="${LIGHT_SYSTEM_DIST:-$ROOT/dist}"
APP="$DIST/$APP_NAME.app"

if [ ! -f "Vendor/link/include/ableton/Link.hpp" ] || [ ! -f "Vendor/link/modules/asio-standalone/asio/include/asio.hpp" ]; then
  echo "Error: the Ableton Link SDK is missing from Vendor/link (with its asio-standalone submodule). Run make bootstrap." >&2
  exit 1
fi

# Never remove a bundle whose executable is in use.
if /bin/ps -axo command= | /usr/bin/grep -Fqx "$APP/Contents/MacOS/LightSystem"; then
  echo "Error: this app is running. Quit it, or set LIGHT_SYSTEM_DIST to build a separate copy." >&2
  exit 1
fi

# RAYS_ARCH=x86_64 builds for Intel Macs (or arm64 for Apple silicon); empty means this Mac's own.
ARCH_FLAGS=()
if [ -n "${RAYS_ARCH:-}" ]; then ARCH_FLAGS=(--arch "$RAYS_ARCH"); fi

echo "==> swift build -c release ${ARCH_FLAGS[*]:-}"
swift build -c release --product LightSystem ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"}
BIN_DIR="$(swift build -c release ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"} --show-bin-path)"

echo "==> Assembling the bundle"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/Licenses" "$APP/Contents/Resources/Profiles" \
  "$APP/Contents/Resources/Controllers"
cp "$BIN_DIR/LightSystem" "$APP/Contents/MacOS/LightSystem"
# Community fixture profiles (Profiles/**/*.json, subfolders kept), loaded at startup next to the built-in ones.
/usr/bin/rsync -a --include='*/' --include='*.json' --exclude='*' "$ROOT/Profiles/" "$APP/Contents/Resources/Profiles/"
# Controller layouts (Controllers/*.json), same loading rules.
find "$ROOT/Controllers" -maxdepth 1 -name '*.json' -exec cp {} "$APP/Contents/Resources/Controllers/" \; 2>/dev/null || true

# Translations (English is the source language in code; see Localization/README.md).
# Every folder there is a shipped language: it is listed in CFBundleLocalizations below and in Setup.
LOCALIZATIONS=""
for lproj in "$ROOT"/Localization/*.lproj; do
  cp -R "$lproj" "$APP/Contents/Resources/"
  LOCALIZATIONS+="<string>$(basename "$lproj" .lproj)</string>"
done

cp "Vendor/link/LICENSE.md" "$APP/Contents/Resources/Licenses/AbletonLink-LICENSE.md"
cp "Vendor/link/GNU-GPL-v2.0.md" "$APP/Contents/Resources/Licenses/GNU-GPL-v2.0.md"
cp "Vendor/link/modules/asio-standalone/asio/LICENSE_1_0.txt" "$APP/Contents/Resources/Licenses/ASIO-BSL-1.0.txt" 2>/dev/null \
  || cp "Vendor/link/modules/asio-standalone/LICENSE_1_0.txt" "$APP/Contents/Resources/Licenses/ASIO-BSL-1.0.txt" 2>/dev/null || true
cat > "$APP/Contents/Resources/Licenses/NOTICE.txt" <<'EOF'
RAYS source code is released under the MIT License:
https://github.com/gasparoff/rays

This application includes Ableton Link (Copyright 2016, Ableton AG), licensed under the
GNU General Public License v2 or later, and standalone ASIO (Boost Software License 1.0).
The application as a whole is therefore distributed under the GNU GPL v2 or later.
The complete corresponding source code is available at the address above.
EOF

# Original three-triangle icon, kept as-is (never regenerated over).
ICON_KEY=""
if [ -f "Assets/LightSystem.icns" ]; then
  cp "Assets/LightSystem.icns" "$APP/Contents/Resources/AppIcon.icns"
  ICON_KEY="<key>CFBundleIconFile</key><string>AppIcon</string>"
else
  echo "Warning: Assets/LightSystem.icns is missing; the app has no icon." >&2
fi

cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleLocalizations</key><array>$LOCALIZATIONS</array>
  <key>CFBundleDisplayName</key><string>$APP_NAME</string>
  <key>CFBundleName</key><string>$APP_NAME</string>
  <key>CFBundleExecutable</key><string>LightSystem</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD_NUMBER</string>
  $ICON_KEY
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.music</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSSupportsAutomaticTermination</key><false/>
  <key>NSSupportsSuddenTermination</key><false/>
  <key>NSLocalNetworkUsageDescription</key>
  <string>RAYS uses the local network to find your DMX interface and send it light data (Art-Net or sACN) and to stay in time with other apps through Ableton Link.</string>
  <key>NSAudioCaptureUsageDescription</key>
  <string>RAYS listens to the music this Mac is playing to keep the lights in time. Nothing is recorded or sent anywhere.</string>
  <key>NSBluetoothAlwaysUsageDescription</key>
  <string>RAYS uses Bluetooth to send colours to an LED strip controller you choose. It does not look for or talk to any other device.</string>
  <key>NSHumanReadableCopyright</key><string>© Manuel Gasparini. MIT source; includes Ableton Link © Ableton AG (GPLv2+).</string>
</dict>
</plist>
EOF
plutil -lint "$APP/Contents/Info.plist" >/dev/null

if [ -z "$SIGN_IDENTITY" ]; then
  echo "==> Ad hoc signature"
  codesign --force --deep --sign - --timestamp=none "$APP"
  # Once more without --deep, with the app's entitlements: this signs the app and its executable.
  codesign --force --sign - --timestamp=none --entitlements "$APP_ENTITLEMENTS" "$APP"
  codesign --verify --strict "$APP"
else
  # Notarization needs every Mach-O signed with the Developer ID, a secure timestamp and the hardened
  # runtime (no --deep). The app's executable is the only Mach-O in the bundle.
  echo "==> Developer ID signature"
  sign() { codesign --force --timestamp --options runtime --sign "$SIGN_IDENTITY" "$@"; }
  sign --entitlements "$APP_ENTITLEMENTS" "$APP"
  codesign --verify --strict --deep --verbose=2 "$APP"
fi

# Without the debugger entitlement the rekordbox beat source cannot read rekordbox: stop here
# instead of shipping an app that only says "re-sign needed".
SIGNED_ENTITLEMENTS="$(codesign -d --entitlements - --xml "$APP" 2>/dev/null || true)"
case "$SIGNED_ENTITLEMENTS" in
  *com.apple.security.cs.debugger*) ;;
  *)
    echo "Error: the signed app lacks com.apple.security.cs.debugger (Scripts/entitlements/rays.entitlements)." >&2
    exit 1
    ;;
esac

echo "Done: $APP"

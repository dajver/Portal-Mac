#!/bin/bash
#
# make_dmg.sh — build Portal, bundle its tools, sign, and package a DMG.
#
#   ./scripts/make_dmg.sh                 # ad-hoc signed, self-contained DMG
#   SIGN_ID="Developer ID Application: NAME (TEAMID)" \
#   NOTARY_PROFILE=portal-notary \
#     ./scripts/make_dmg.sh              # signed + notarized + stapled DMG
#
# Env vars:
#   SIGN_ID         codesign identity (default "-" = ad-hoc)
#   NOTARY_PROFILE  notarytool keychain profile name (skip to not notarize)
#   VERSION         version string for the dmg name (default 1.0)
#
set -euo pipefail
cd "$(dirname "$0")/.."

SIGN_ID="${SIGN_ID:--}"
VERSION="${VERSION:-1.0}"
BUILD=/tmp/PortalRelease
APP="$BUILD/Portal.app"
ENTITLEMENTS=/tmp/portal.entitlements

echo "==> 1/5  Building Release"
rm -rf "$BUILD"
xcodebuild -project Portal.xcodeproj -scheme Portal -configuration Release \
  -destination 'platform=macOS' CONFIGURATION_BUILD_DIR="$BUILD" \
  build >/dev/null
echo "    built $APP"

echo "==> 2/5  Bundling adb / scrcpy / dylibs"
SIGN_ID="$SIGN_ID" scripts/bundle_tools.sh "$APP" | tail -1

echo "==> 3/5  Signing the app ($SIGN_ID)"
if [ "$SIGN_ID" = "-" ]; then
  codesign --force --sign - "$APP"
else
  # Hardened runtime + allow loading our own (Developer-ID-signed) dylibs.
  # device.camera: iOS mirroring captures the device as an AVCaptureDevice.
  cat > "$ENTITLEMENTS" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>com.apple.security.cs.disable-library-validation</key><true/>
  <key>com.apple.security.device.camera</key><true/>
</dict></plist>
PLIST
  codesign --force --timestamp --options runtime \
    --entitlements "$ENTITLEMENTS" --sign "$SIGN_ID" "$APP"
fi
codesign --verify --deep --strict "$APP" && echo "    signature OK"

echo "==> 4/5  Building DMG"
STAGE=/tmp/portal_dmg_stage
rm -rf "$STAGE"; mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
OUT="$PWD/Portal-$VERSION.dmg"
rm -f "$OUT"
hdiutil create -volname "Portal" -srcfolder "$STAGE" -ov -format UDZO "$OUT" >/dev/null
echo "    created $OUT"

echo "==> 5/5  Notarization"
if [ -n "${NOTARY_PROFILE:-}" ] && [ "$SIGN_ID" != "-" ]; then
  echo "    submitting (this can take a minute)…"
  xcrun notarytool submit "$OUT" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$OUT"
  echo "    notarized + stapled"
else
  echo "    skipped (ad-hoc build). Recipients must bypass Gatekeeper once."
fi

echo
echo "Done → $OUT ($(du -h "$OUT" | cut -f1))"

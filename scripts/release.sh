#!/usr/bin/env bash
# Builds what a GitHub release ships, in dist/:
#   WoofStack.app.zip + .sha256   the in-app update (running copies install it themselves)
#   WoofStack-<version>.dmg       for new installs, plus an unversioned WoofStack.dmg
# The app is universal (Apple silicon + Intel).
#
# Signing: ad-hoc by default. This script never picks a certificate from the keychain
# by itself. Set SIGN_IDENTITY (or put it in scripts/signing.local, see the .example)
# to sign with a certificate you own. Keep the same signer from release to release:
# the in-app updater refuses an update signed by someone else.
# NOTARY_PROFILE  notarytool keychain profile, to notarize (needs Developer ID).
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Support/Info.plist)"
WORK="build/release"
APP="$WORK/WoofStack.app"
DMG="dist/WoofStack-$VERSION.dmg"
rm -rf "$WORK" && mkdir -p "$WORK" dist

echo "▸ Drawing the icon"
swift scripts/assets/draw.swift icon "$WORK/icon-1024.png"
ICONSET="$WORK/AppIcon.iconset"; mkdir -p "$ICONSET"
for s in 16 32 128 256 512; do
  sips -z $s $s "$WORK/icon-1024.png" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) "$WORK/icon-1024.png" --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$WORK/AppIcon.icns"

echo "▸ Building universal binary"
swift build -c release --arch arm64 --arch x86_64
BIN="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/WoofStack"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/WoofStack"
cp Support/Info.plist "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"
cp "$WORK/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

echo "▸ Signing"
[[ -z "${SIGN_IDENTITY:-}" && -f scripts/signing.local ]] && source scripts/signing.local
IDENTITY="${SIGN_IDENTITY:-}"
TIMESTAMP="--timestamp=none"; [[ "$IDENTITY" == "Developer ID"* ]] && TIMESTAMP="--timestamp"
if [[ -n "$IDENTITY" ]]; then
  scripts/confirm-identity.sh "$IDENTITY" || exit 1
  codesign --force --options runtime "$TIMESTAMP" --sign "$IDENTITY" "$APP"
  echo "  signed with $(echo "$IDENTITY" | sed -E 's/:.*//')"
else
  codesign --force --options runtime --sign - "$APP"
  echo "  ad-hoc signed (set SIGN_IDENTITY to use a certificate you own)"
fi
codesign --verify --deep --strict "$APP"

if [[ -n "${NOTARY_PROFILE:-}" ]]; then
  echo "▸ Notarizing the app"
  ditto -c -k --sequesterRsrc --keepParent "$APP" "$WORK/notarize.zip"
  xcrun notarytool submit "$WORK/notarize.zip" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$APP"
fi

echo "▸ Packaging the in-app update (zip + checksum)"
rm -f dist/WoofStack.app.zip dist/WoofStack.app.zip.sha256
ditto -c -k --sequesterRsrc --keepParent "$APP" dist/WoofStack.app.zip
(cd dist && shasum -a 256 WoofStack.app.zip > WoofStack.app.zip.sha256)

echo "▸ Building the DMG"
STAGE="$WORK/dmg"; mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
cat > "$STAGE/Blocked by macOS? Read me.txt" <<'TXT'
WoofStack was blocked by macOS?

This build isn't notarized by Apple. Two ways to open it:

1. THE QUICK WAY: paste this into Terminal and press Return

   curl -fsSL https://raw.githubusercontent.com/oknicedev/woofstack/main/install.sh | bash

   It downloads WoofStack from GitHub, checks its checksum, installs it in
   Applications and opens it. No password needed.

2. THE SYSTEM SETTINGS WAY

   - In the "WoofStack.app" Not Opened dialog, click Done.
   - Open System Settings → Privacy & Security, scroll down, click Open Anyway.
   - Confirm, then click Open.

You only need to do this once. Later versions install from inside the app.
https://github.com/oknicedev/woofstack
TXT
rm -f "$DMG"
hdiutil create -quiet -volname "WoofStack" -srcfolder "$STAGE" -fs HFS+ -format UDZO -imagekey zlib-level=9 "$DMG"
if [[ "$IDENTITY" == "Developer ID"* ]]; then codesign --force "$TIMESTAMP" --sign "$IDENTITY" "$DMG"; fi
if [[ -n "${NOTARY_PROFILE:-}" ]]; then
  xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$DMG"
fi
cp "$DMG" dist/WoofStack.dmg

echo "✓ $DMG ($(du -h "$DMG" | cut -f1)) + dist/WoofStack.dmg + dist/WoofStack.app.zip (in-app update)"

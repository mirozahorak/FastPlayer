#!/bin/zsh
# Builds a Developer ID signed, notarized and stapled FastPlayer DMG for a GitHub release.
# See HOW_TO_RELEASE.md for the one-time setup (local signing files and the keychain profile).
#
# Notarization uses the notarytool keychain profile FastPlayerNotary (or $NOTARY_PROFILE). If that
# profile doesn't exist, it uses the App Store Connect API key of the `asc` CLI
# (https://github.com/rudrankriyam/App-Store-Connect-CLI), set up with `asc auth login`.
#
# Usage: scripts/build-release.sh [--skip-notarize]
# Output: build/release/FastPlayer-VERSION.dmg and FastPlayer-VERSION.dmg.sha256
set -euo pipefail

cd "$(dirname "$0")/.."
profile=${NOTARY_PROFILE:-FastPlayerNotary}
notarize=1
[[ ${1:-} == --skip-notarize ]] && notarize=0

[[ -f exportOptions.local.plist ]] || { echo "Missing exportOptions.local.plist (see HOW_TO_RELEASE.md)" >&2; exit 1; }
notary=""
if (( notarize )); then
  if xcrun notarytool history --keychain-profile "$profile" >/dev/null 2>&1; then
    notary=notarytool
  elif command -v asc >/dev/null && asc auth doctor >/dev/null 2>&1; then
    notary=asc
  else
    echo "No notarytool profile '$profile' and no working 'asc' login (see HOW_TO_RELEASE.md)," >&2
    echo "or use --skip-notarize." >&2
    exit 1
  fi
  echo "==> Notarizing with $notary"
fi

# Submits a zip or dmg and waits; fails unless Apple accepts it.
notarize_file() {
  if [[ $notary == notarytool ]]; then
    xcrun notarytool submit "$1" --keychain-profile "$profile" --wait --output-format json > "$out/notary.json"
  else
    asc notarization submit --file "$1" --wait --timeout 1h > "$out/notary.json"
  fi
  cat "$out/notary.json"; echo
  grep -q '"Accepted"' "$out/notary.json" || { echo "Notarization of $1 was not accepted" >&2; exit 1; }
}

out=build/release
rm -rf "$out" && mkdir -p "$out"

echo "==> Archiving"
xcodebuild -quiet -project FastPlayer.xcodeproj -scheme FastPlayer -configuration Release \
  -archivePath "$out/FastPlayer.xcarchive" archive
echo "==> Exporting with Developer ID"
xcodebuild -quiet -exportArchive -archivePath "$out/FastPlayer.xcarchive" \
  -exportOptionsPlist exportOptions.local.plist -exportPath "$out/export"

app="$out/export/FastPlayer.app"
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$app/Contents/Info.plist")
identity=$(codesign -dvv "$app" 2>&1 | sed -n 's/^Authority=\(Developer ID Application:.*\)$/\1/p' | head -1)
[[ -n "$identity" ]] || { echo "The exported app is not signed with a Developer ID Application certificate" >&2; exit 1; }
codesign --verify --strict --deep "$app"
codesign -d --entitlements - "$app" 2>/dev/null | grep -q app-sandbox || { echo "Sandbox entitlement missing" >&2; exit 1; }

if (( notarize )); then
  echo "==> Notarizing the app"
  ditto -c -k --keepParent "$app" "$out/FastPlayer-app.zip"
  notarize_file "$out/FastPlayer-app.zip"
  xcrun stapler staple "$app"
  rm "$out/FastPlayer-app.zip"
fi

echo "==> Building the DMG"
dmg="$out/FastPlayer-$version.dmg"
stage="$out/dmg"
mkdir -p "$stage"
ditto "$app" "$stage/FastPlayer.app"
ln -s /Applications "$stage/Applications"
hdiutil create -quiet -volname "FastPlayer $version" -srcfolder "$stage" -fs HFS+ -format UDZO -ov "$dmg"
rm -rf "$stage"
codesign --force --timestamp --sign "$identity" "$dmg"

if (( notarize )); then
  echo "==> Notarizing the DMG"
  notarize_file "$dmg"
  xcrun stapler staple "$dmg"
  xcrun stapler validate "$dmg"
  spctl --assess --type open --context context:primary-signature --verbose "$dmg"
  spctl --assess --type execute --verbose "$app"
fi

rm -f "$out/notary.json"
(cd "$out" && shasum -a 256 "$(basename "$dmg")" > "$(basename "$dmg").sha256")
echo "==> Done: $dmg"
cat "$dmg.sha256"

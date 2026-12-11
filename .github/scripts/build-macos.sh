#!/bin/bash
# Builds SnowWorld.app for Apple silicon and Intel Macs and packs it as SnowWorld.zip.
# With an App Store Connect API key in the environment it is signed with the team's Developer ID
# certificate, which Apple keeps (cloud signing), notarized and stapled, so that it opens without a warning.
# Otherwise it is signed ad hoc.
#   APPLE_API_KEY        the contents of the AuthKey_….p8 file of a team key with Admin access
#   APPLE_API_KEY_ID     its key ID
#   APPLE_API_ISSUER_ID  the issuer ID shown above the keys
#   APPLE_TEAM_ID        the team that signs
# Usage: build-macos.sh <output folder>
set -euo pipefail
out=$(mkdir -p "$1" && cd "$1" && pwd)
tuist generate --no-open
# Signed ad hoc with the hardened runtime, which a Developer ID signature keeps.
build=(-workspace SnowWorld.xcworkspace -scheme SnowWorld -configuration Release -destination 'generic/platform=macOS'
  ARCHS='arm64 x86_64' ONLY_ACTIVE_ARCH=NO CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM=
  PROVISIONING_PROFILE_SPECIFIER= CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO -quiet)

if [[ -z ${APPLE_API_KEY:-} ]]; then
  xcodebuild build "${build[@]}" -derivedDataPath "$out/derived"
  app="$out/derived/Build/Products/Release/SnowWorld.app"
else
  for name in APPLE_API_KEY_ID APPLE_API_ISSUER_ID APPLE_TEAM_ID; do
    [[ -n ${!name:-} ]] || { echo "$name is missing"; exit 1; }
  done
  key="$out/AuthKey.p8"
  trap 'rm -f "$key"' EXIT
  (umask 077 && printf '%s\n' "$APPLE_API_KEY" > "$key")
  auth=(-authenticationKeyPath "$key" -authenticationKeyID "$APPLE_API_KEY_ID" -authenticationKeyIssuerID "$APPLE_API_ISSUER_ID")
  xcodebuild archive "${build[@]}" ENABLE_HARDENED_RUNTIME=YES -archivePath "$out/SnowWorld.xcarchive"
  cat > "$out/export.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>method</key><string>developer-id</string>
<key>signingStyle</key><string>automatic</string>
<key>teamID</key><string>$APPLE_TEAM_ID</string>
</dict></plist>
PLIST
  xcodebuild -exportArchive -archivePath "$out/SnowWorld.xcarchive" -exportPath "$out/export" \
    -exportOptionsPlist "$out/export.plist" -allowProvisioningUpdates "${auth[@]}"
  app="$out/export/SnowWorld.app"
fi

binary="$app/Contents/MacOS/SnowWorld"
archs=$(lipo -archs "$binary")
[[ $archs == *arm64* && $archs == *x86_64* ]] || { echo "Not universal: $archs"; exit 1; }
codesign --verify --deep --strict "$app"
signature=$(codesign -dvv "$app" 2>&1)

if [[ -z ${APPLE_API_KEY:-} ]]; then
  [[ $signature == *Signature=adhoc* ]] || { echo "$signature"; exit 1; }
  echo "Signed ad hoc: macOS will warn on first opening."
else
  [[ $signature == *"Authority=Developer ID Application"* && $signature == *"(runtime)"* ]] || { echo "$signature"; exit 1; }
  ditto -c -k --keepParent "$app" "$out/notarize.zip"
  notary=(--key "$key" --key-id "$APPLE_API_KEY_ID" --issuer "$APPLE_API_ISSUER_ID")
  result=$(xcrun notarytool submit "$out/notarize.zip" "${notary[@]}" --wait --timeout 40m --output-format json) || true
  echo "$result"
  if [[ $result != *'"status":"Accepted"'* ]]; then
    submission=$(printf '%s' "$result" | /usr/bin/python3 -c 'import json,sys; print(json.load(sys.stdin).get("id",""))' 2>/dev/null || true)
    [[ -n $submission ]] && xcrun notarytool log "$submission" "${notary[@]}" || true
    echo "Notarization was not accepted."
    exit 1
  fi
  xcrun stapler staple "$app"
  xcrun stapler validate "$app"
  spctl --assess --type execute -vv "$app"
  echo "Signed with Developer ID and notarized: it opens without a warning."
fi

rm -f "$out/SnowWorld.zip"
ditto -c -k --keepParent "$app" "$out/SnowWorld.zip"
echo "$(lipo -archs "$binary"), $(du -h "$out/SnowWorld.zip" | cut -f1)"

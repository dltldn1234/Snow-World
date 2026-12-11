#!/bin/bash
# Builds SnowWorld.app for Apple silicon and Intel Macs and packs it as SnowWorld.zip.
# With a Developer ID certificate in the environment it is signed with it, notarized and stapled,
# so that it opens without a warning; otherwise it is signed ad hoc.
#   MACOS_CERTIFICATE           the Developer ID Application certificate and key, as a base64 .p12
#   MACOS_CERTIFICATE_PASSWORD  the password of that .p12
#   APPLE_ID, APPLE_APP_PASSWORD, APPLE_TEAM_ID  the account that notarizes, with an app-specific password
# Usage: build-macos.sh <output folder>
set -euo pipefail
out=$(mkdir -p "$1" && cd "$1" && pwd)

identity=-
signing=(CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM=)
if [[ -n ${MACOS_CERTIFICATE:-} ]]; then
  for name in MACOS_CERTIFICATE_PASSWORD APPLE_ID APPLE_APP_PASSWORD APPLE_TEAM_ID; do
    [[ -n ${!name:-} ]] || { echo "$name is missing"; exit 1; }
  done
  # A keychain of its own, gone when the build is.
  keychain="$out/signing.keychain-db"
  secret=$(uuidgen)
  trap 'security delete-keychain "$keychain" 2>/dev/null || true' EXIT
  security create-keychain -p "$secret" "$keychain"
  security set-keychain-settings -lut 21600 "$keychain"
  security unlock-keychain -p "$secret" "$keychain"
  certificate="$out/certificate.p12"
  printf '%s' "$MACOS_CERTIFICATE" | base64 --decode > "$certificate"
  security import "$certificate" -k "$keychain" -P "$MACOS_CERTIFICATE_PASSWORD" -T /usr/bin/codesign >/dev/null
  rm -f "$certificate"
  security set-key-partition-list -S apple-tool:,apple: -s -k "$secret" "$keychain" >/dev/null
  read -ra others <<< "$(security list-keychains -d user | tr -d '"')"
  security list-keychains -d user -s "$keychain" "${others[@]}"
  identity=$(security find-identity -v -p codesigning "$keychain" | grep -o '"Developer ID Application: [^"]*"' | head -1 | tr -d '"' || true)
  [[ -n $identity ]] || { echo "MACOS_CERTIFICATE holds no Developer ID Application certificate"; exit 1; }
  # Notarization asks for the hardened runtime and a secure timestamp.
  signing=(CODE_SIGN_IDENTITY="$identity" DEVELOPMENT_TEAM="$APPLE_TEAM_ID" ENABLE_HARDENED_RUNTIME=YES
    OTHER_CODE_SIGN_FLAGS="--timestamp --keychain $keychain")
fi

tuist generate --no-open
xcodebuild build \
  -workspace SnowWorld.xcworkspace -scheme SnowWorld -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath "$out/derived" \
  ARCHS='arm64 x86_64' ONLY_ACTIVE_ARCH=NO \
  CODE_SIGN_STYLE=Manual PROVISIONING_PROFILE_SPECIFIER= CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO \
  "${signing[@]}" \
  -quiet
app="$out/derived/Build/Products/Release/SnowWorld.app"
binary="$app/Contents/MacOS/SnowWorld"
archs=$(lipo -archs "$binary")
[[ $archs == *arm64* && $archs == *x86_64* ]] || { echo "Not universal: $archs"; exit 1; }
codesign --verify --deep --strict "$app"
signature=$(codesign -dv "$app" 2>&1)

if [[ $identity == - ]]; then
  [[ $signature == *Signature=adhoc* ]] || { echo "$signature"; exit 1; }
  echo "Signed ad hoc: macOS will warn on first opening."
else
  [[ $signature == *"Authority=Developer ID Application"* && $signature == *"(runtime)"* ]] || { echo "$signature"; exit 1; }
  ditto -c -k --keepParent "$app" "$out/notarize.zip"
  result=$(xcrun notarytool submit "$out/notarize.zip" \
    --apple-id "$APPLE_ID" --password "$APPLE_APP_PASSWORD" --team-id "$APPLE_TEAM_ID" \
    --wait --timeout 40m --output-format json) || true
  rm -f "$out/notarize.zip"
  echo "$result"
  submission=$(printf '%s' "$result" | /usr/bin/python3 -c 'import json,sys; print(json.load(sys.stdin).get("id",""))' 2>/dev/null || true)
  if [[ $result != *'"status":"Accepted"'* ]]; then
    [[ -n $submission ]] && xcrun notarytool log "$submission" \
      --apple-id "$APPLE_ID" --password "$APPLE_APP_PASSWORD" --team-id "$APPLE_TEAM_ID" || true
    echo "Notarization was not accepted."
    exit 1
  fi
  xcrun stapler staple "$app"
  xcrun stapler validate "$app"
  spctl --assess --type execute -vv "$app"
  echo "Signed with $identity and notarized: it opens without a warning."
fi

rm -f "$out/SnowWorld.zip"
ditto -c -k --keepParent "$app" "$out/SnowWorld.zip"
echo "$(lipo -archs "$binary"), $(du -h "$out/SnowWorld.zip" | cut -f1)"

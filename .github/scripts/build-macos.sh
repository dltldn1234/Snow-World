#!/bin/bash
# Builds SnowWorld.app for Apple silicon and Intel Macs, signs it ad hoc and packs it as SnowWorld.zip.
# Usage: build-macos.sh <output folder>
set -euo pipefail
out=$(mkdir -p "$1" && cd "$1" && pwd)
tuist generate --no-open
xcodebuild build \
  -workspace SnowWorld.xcworkspace -scheme SnowWorld -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath "$out/derived" \
  ARCHS='arm64 x86_64' ONLY_ACTIVE_ARCH=NO \
  CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER= \
  CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO \
  -quiet
app="$out/derived/Build/Products/Release/SnowWorld.app"
binary="$app/Contents/MacOS/SnowWorld"
archs=$(lipo -archs "$binary")
[[ $archs == *arm64* && $archs == *x86_64* ]] || { echo "Not universal: $archs"; exit 1; }
codesign --verify --deep --strict "$app"
signature=$(codesign -dv "$app" 2>&1)
[[ $signature == *Signature=adhoc* ]] || { echo "$signature"; exit 1; }
rm -f "$out/SnowWorld.zip"
ditto -c -k --keepParent "$app" "$out/SnowWorld.zip"
echo "$(lipo -archs "$binary"), $(du -h "$out/SnowWorld.zip" | cut -f1)"

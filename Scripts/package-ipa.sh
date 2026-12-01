#!/usr/bin/env bash
set -euo pipefail
mkdir -p artifacts build
xcodebuild -project MikuSpace.xcodeproj -scheme MikuSpace -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath build/Device \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
mkdir -p "$stage/Payload"
app=build/Device/Build/Products/Release-iphoneos/MikuSpace.app
/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Info.plist"
test "$(/usr/libexec/PlistBuddy -c 'Print :DTPlatformName' "$app/Info.plist")" = iphoneos
lipo -verify_arch arm64 "$app/MikuSpace"
ditto "$app" "$stage/Payload/MikuSpace.app"
ditto -c -k --norsrc --keepParent "$stage/Payload" artifacts/MikuSpace.ipa
unzip -tq artifacts/MikuSpace.ipa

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
lipo "$app/MikuSpace" -verify_arch arm64
packaged_app="$stage/Payload/MikuSpace.app"
ditto "$app" "$packaged_app"
widget="$packaged_app/PlugIns/MikuSpaceWidget.appex"
test "$(/usr/libexec/PlistBuddy -c 'Print :NSExtension:NSExtensionPointIdentifier' "$widget/Info.plist")" = com.apple.widgetkit-extension
lipo "$widget/MikuSpaceWidget" -verify_arch arm64
# Leave a capability template for the user's re-signing tool.
codesign --force --sign - --entitlements MikuSpace.entitlements "$widget"
codesign --force --sign - --entitlements MikuSpace.entitlements "$packaged_app"
codesign --verify --deep "$packaged_app"
for component in "$packaged_app" "$widget"; do
  codesign --display --entitlements :- "$component" 2>/dev/null | grep -F 'group.com.gugumiku.mikuspace.widget'
done
ditto -c -k --norsrc --keepParent "$stage/Payload" artifacts/MikuSpace.ipa
unzip -tq artifacts/MikuSpace.ipa

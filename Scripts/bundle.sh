#!/bin/bash
# Builds dist/XType.app as a universal, ad-hoc signed app. Usage: Scripts/bundle.sh [--native]
set -euo pipefail
cd "$(dirname "$0")/.."
archs=(--arch arm64 --arch x86_64); [[ "${1:-}" == "--native" ]] && archs=()
swift build -c release ${archs[@]+"${archs[@]}"} --product XTypeApp
swift build -c release ${archs[@]+"${archs[@]}"} --product xtype
bin=$(swift build -c release ${archs[@]+"${archs[@]}"} --show-bin-path)
app=dist/XType.app; rm -rf "$app"; mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$app/Contents/Helpers"
cp "$bin/XTypeApp" "$app/Contents/MacOS/XType"; cp "$bin/xtype" "$app/Contents/Helpers/xtype"
cp -R Resources/Scripts docs "$app/Contents/Resources/"; cp Resources/Info.plist "$app/Contents/Info.plist"
version=$(cat VERSION); plutil -replace CFBundleShortVersionString -string "$version" "$app/Contents/Info.plist"; plutil -replace CFBundleVersion -string "$version" "$app/Contents/Info.plist"
codesign --force --options runtime --entitlements Resources/XType.entitlements --sign "${SIGN_ID:--}" "$app/Contents/Helpers/xtype"
codesign --force --options runtime --entitlements Resources/XType.entitlements --sign "${SIGN_ID:--}" "$app"
codesign --verify --deep --strict "$app"; lipo -archs "$app/Contents/MacOS/XType"

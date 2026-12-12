#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
app=build/Build/Products/Release/AudioLeveler.app
plist="$app/Contents/Info.plist"
version=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$plist")
test "$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$plist")" = local.yishen.AudioLeveler
test -s "$app/Contents/Resources/AudioLeveler.icns"
test ! -e "$app/Contents/PlugIns/AudioLevelerTests.xctest"
codesign --verify --strict "$app"
mkdir -p build/dist
zip="build/dist/AudioLeveler-$version.zip"
ditto -c -k --keepParent "$app" "$zip"
unzip -tq "$zip"
shasum -a 256 "$zip"

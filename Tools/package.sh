#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
app=build/Build/Products/Release/AudioLeveler.app
plist="$app/Contents/Info.plist"
version=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$plist")
version="$version$(/usr/libexec/PlistBuddy -c "Print :AudioLevelerVersionSuffix" "$plist" 2>/dev/null || true)"
test "$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$plist")" = local.yishen.AudioLeveler
test -s "$app/Contents/Resources/AudioLeveler.icns"
test ! -e "$app/Contents/PlugIns/AudioLevelerTests.xctest"
codesign --verify --strict "$app"
mkdir -p build/dist
volume="AudioLeveler $version"
dmg="build/dist/AudioLeveler-$version.dmg"
mount="/Volumes/$volume"
if [ -e "$mount" ]; then
    echo "请先推出 $volume" >&2
    exit 1
fi
work=$(mktemp -d build/dmg.XXXXXX)
attached=false
cleanup() {
    if $attached; then hdiutil detach "$mount" || return 1; fi
    rm -rf "$work"
}
trap cleanup EXIT
mkdir "$work/content"
ditto "$app" "$work/content/AudioLeveler.app"
ln -s /Applications "$work/content/Applications"
hdiutil create -quiet -fs HFS+ -format UDRW -volname "$volume" -srcfolder "$work/content" "$work/layout.dmg"
hdiutil attach -quiet -nobrowse -mountpoint "$mount" "$work/layout.dmg"
attached=true
osascript - "$volume" <<'APPLESCRIPT'
on run argv
    set volumeName to item 1 of argv
    tell application "Finder"
        tell disk volumeName
            open
            set current view of container window to icon view
            set toolbar visible of container window to false
            set statusbar visible of container window to false
            set bounds of container window to {200, 160, 760, 460}
            set opts to icon view options of container window
            set arrangement of opts to not arranged
            set icon size of opts to 112
            set position of item "AudioLeveler.app" to {135, 125}
            set position of item "Applications" to {420, 125}
            update without registering applications
            delay 1
            close
        end tell
    end tell
end run
APPLESCRIPT
sleep 2
test -s "$mount/.DS_Store"
hdiutil detach "$mount"
attached=false
hdiutil convert -quiet "$work/layout.dmg" -format UDZO -o "$work/final.dmg"
hdiutil verify -quiet "$work/final.dmg"
mv "$work/final.dmg" "$dmg"
shasum -a 256 "$dmg"

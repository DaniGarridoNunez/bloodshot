#!/bin/sh
# Builds build/Vial.app. Pass --dev for a fast, unoptimised build.
#
# macOS remembers screen, camera and microphone permission by signature, so the app is signed with
# the first development certificate on this Mac. Without one it is signed ad hoc and macOS asks
# again after every build.
set -eu
cd "$(dirname "$0")/.."
PATH="$PWD/.toolchain/blood:$PATH"
app=build/Vial.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$app/Contents/Helpers"
swiftc -O -swift-version 6 -parse-as-library -target arm64-apple-macos26.0 mac/words/*.swift -o "$app/Contents/Helpers/vial-words"
blood build vial.main -o "$app/Contents/MacOS/Vial" "${1:---release}"
cp mac/Info.plist "$app/Contents/Info.plist"
xcrun actool mac/Vial.icon --compile "$app/Contents/Resources" --app-icon Vial --platform macosx \
	--minimum-deployment-target 26.0 --output-partial-info-plist build/icon.plist >/dev/null
id=$(security find-identity -v -p codesigning | awk 'NR == 1 && $2 ~ /^[0-9A-F]+$/ { print $2 }')
codesign --force --sign "${id:--}" --identifier app.vial.words "$app/Contents/Helpers/vial-words"
codesign --force --sign "${id:--}" "$app"
echo "$app"

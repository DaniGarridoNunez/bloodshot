#!/bin/sh
# Builds build/Bloodshot.app.
#   --test  one that obeys the test switches of docs/design.md, which every test script needs. Not for daily use:
#           any program could start it with a script and see the screen through it
#   --dev   a fast, unoptimised build
#
# macOS remembers screen, camera and microphone permission by signature, so the app is signed with
# the first development certificate on this Mac. Without one it is signed ad hoc and macOS asks
# again after every build. SIGN=<name> takes another certificate, as scripts/release.sh does.
set -eu
cd "$(dirname "$0")/.."
PATH="$PWD/.toolchain/blood:$PATH"
app=build/Bloodshot.app
mode=--release
switches=
for a; do
	case $a in
	--test) switches=1 ;;
	--dev) mode=--dev ;;
	*) echo "bundle.sh does not know $a" >&2; exit 2 ;;
	esac
done
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$app/Contents/Helpers"
swiftc -O -swift-version 6 -parse-as-library -target arm64-apple-macos26.0 mac/words/*.swift -o "$app/Contents/Helpers/bloodshot-words"
blood build bloodshot.main -o "$app/Contents/MacOS/Bloodshot" $mode
cp mac/Info.plist "$app/Contents/Info.plist"
[ -z "$switches" ] || plutil -insert BloodshotTestSwitches -bool true "$app/Contents/Info.plist"
# Full paths, because actool leaves a helper running that takes others from the folder it was first started in.
xcrun actool "$PWD/mac/Bloodshot.icon" --compile "$PWD/$app/Contents/Resources" --app-icon Bloodshot --platform macosx \
	--minimum-deployment-target 26.0 --output-partial-info-plist "$PWD/build/icon.plist" >build/icon.log || { cat build/icon.log >&2; exit 1; }
# What ends up inside the app wants its licences to go along.
mkdir "$app/Contents/Resources/Licences"
cp LICENSE "$app/Contents/Resources/Licences/Bloodshot.txt"
cp .toolchain/blood/LICENSE "$app/Contents/Resources/Licences/Blood.txt"
cp .toolchain/blood/THIRD-PARTY-NOTICES.md .toolchain/blood/UNICODE-LICENSE.txt "$app/Contents/Resources/Licences/"
id=$(security find-identity -v -p codesigning | awk -v who="${SIGN:-Apple Development}" 'index($0, "\"" who) { print $2; exit }')
stamp=--timestamp=none
if [ -n "${SIGN:-}" ]; then
	[ -n "$id" ] || { echo "There is no certificate \"$SIGN\" on this Mac." >&2; exit 1; }
	stamp=--timestamp
fi
# The hardened runtime keeps other programs from putting their code into Bloodshot and using its permissions.
codesign --force --options runtime $stamp --sign "${id:--}" --identifier app.bloodshot.words "$app/Contents/Helpers/bloodshot-words"
codesign --force --options runtime $stamp --entitlements mac/Bloodshot.entitlements --sign "${id:--}" "$app"
echo "$app"

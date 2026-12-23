#!/bin/sh
# Makes the download, build/Bloodshot.dmg: builds Bloodshot, signs it for all Macs, lets Apple check it and packs it.
# Needs uv, a "Developer ID Application" certificate, and once: xcrun notarytool store-credentials bloodshot
set -eu
cd "$(dirname "$0")/.."
who="Developer ID Application"
app=build/Bloodshot.app
disk=build/Bloodshot.dmg
[ -z "$(git status --porcelain)" ] || { echo "Commit first, so that everybody can build what you hand out." >&2; exit 1; }

# Apple answers "Invalid" with exit code 0.
check() {
	xcrun notarytool submit "$1" --keychain-profile bloodshot --wait | tee build/notary.txt
	grep -q "status: Accepted" build/notary.txt || { echo "Apple refused $1. xcrun notarytool log <id> --keychain-profile bloodshot says why." >&2; exit 1; }
}

SIGN=$who scripts/bundle.sh
ditto -c -k --keepParent "$app" build/Bloodshot.zip
check build/Bloodshot.zip
xcrun stapler staple "$app"
rm -f "$disk" build/Bloodshot.zip
uvx dmgbuild==1.6.7 -s mac/disk/settings.py -D app="$app" -D here=mac/disk Bloodshot "$disk"
codesign --sign "$who" --timestamp "$disk"
check "$disk"
xcrun stapler staple "$disk"
# As other Macs see it. A mark that packing left on the app would spoil its signature.
spctl --assess --type open --context context:primary-signature --verbose "$disk"
inside=$(mktemp -d)
hdiutil attach -quiet -nobrowse -readonly -mountpoint "$inside" "$disk"
trap 'hdiutil detach -quiet "$inside"' EXIT
codesign --verify --deep --strict "$inside/Bloodshot.app"
spctl --assess --type execute --verbose "$inside/Bloodshot.app"
echo "$disk, version $(plutil -extract CFBundleShortVersionString raw mac/Info.plist)"

#!/bin/sh
# Builds Bloodshot and puts it into the Applications folder, where Spotlight finds it. Run it again to update.
#   scripts/install.sh           builds a new one first
#   scripts/install.sh --built   takes the one that is in build/ already
#   TO=<folder>                  puts it there and not into /Applications
set -eu
cd "$(dirname "$0")/.."
to=${TO:-/Applications}
app=$to/Bloodshot.app
new=$to/.Bloodshot.app.new
# Agents run the same program with `mcp` behind it. They keep the old one until they start it again.
if ps -axww -o args= | grep -qxF "$app/Contents/MacOS/Bloodshot"; then
	echo "Bloodshot is open. Quit it and run this again." >&2
	exit 1
fi
if [ -e "$app" ] && [ "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist" 2>/dev/null)" != app.bloodshot.Bloodshot ]; then
	echo "$app is another program. Move it away first." >&2
	exit 1
fi
[ "${1:-}" = --built ] || scripts/bundle.sh >/dev/null
if plutil -extract BloodshotTestSwitches raw build/Bloodshot.app/Contents/Info.plist >/dev/null 2>&1; then
	echo "build/Bloodshot.app is for the tests. Run this without --built." >&2
	exit 1
fi
rm -rf "$new"
ditto build/Bloodshot.app "$new"
codesign --verify --deep --strict "$new"
rm -rf "$app"
mv "$new" "$app"
# With the one in build/ still there, Spotlight would list the app twice.
ls=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
"$ls" -u "$PWD/build/Bloodshot.app" >/dev/null 2>&1 || true
rm -rf build/Bloodshot.app
"$ls" -f "$app"
mdimport "$app" 2>/dev/null || true
echo "$app"

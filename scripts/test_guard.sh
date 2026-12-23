#!/bin/sh
# Nobody may borrow Vial's permission to see the screen: not with the test switches, not with code of their own.
#   scripts/test_guard.sh [<Vial.app>]   a test build, or an installed one
set -eu
cd "$(dirname "$0")/.."
app=${1:-build/Vial.app}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
bad=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: $2, not $3"; bad=1; fi; }
# As an agent it ends when nothing more comes in, and opens no window.
run() { rc=0; (exec env "$1" "$2/Contents/MacOS/Vial" mcp </dev/null >/dev/null 2>&1) 2>/dev/null || rc=$?; }

ditto "$app" "$work/plain.app"
plutil -remove VialTestSwitches "$work/plain.app/Contents/Info.plist" >/dev/null 2>&1 || true
codesign --force --options runtime --entitlements mac/Vial.entitlements --sign - "$work/plain.app" 2>/dev/null
ditto "$work/plain.app" "$work/forged.app"
plutil -insert VialTestSwitches -bool true "$work/forged.app/Contents/Info.plist"
for s in FAKE POINTER SCREEN CAMERA PHONE WORDS TRASH DRIVE; do
	run VIAL_$s=1 "$work/plain.app"
	check "VIAL_$s is refused" $rc 78
done
run VIAL_FAKE=1 "$work/forged.app"
check "a mark that the signature does not cover does not help" $([ $rc = 0 ] && echo runs || echo ends) ends
run NOTHING=1 "$app"
check "it runs without a switch" $rc 0

printf '#include <unistd.h>\n__attribute__((constructor)) static void in(void) { _exit(7); }\n' > "$work/in.c"
cc -dynamiclib "$work/in.c" -o "$work/in.dylib"
run DYLD_INSERT_LIBRARIES="$work/in.dylib" "$app"
check "code from outside does not run in it" $rc 0
exit $bad

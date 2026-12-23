#!/bin/sh
# Builds the capture half of `lens` with its test program and runs it. Opens small windows of its own
# for about a minute, records only those, and removes the recordings. The screen has to be unlocked.
#   scripts/test_capture.sh                 every check
#   ONLY=area,move scripts/test_capture.sh  only those, see the list at the end of capture_test.m
#   scripts/test_capture.sh load W H SECS   what recording a window of W by H points costs
set -eu
cd "$(dirname "$0")/.."
mkdir -p build
# All of it: the two halves share what makes films and voices.
files=$(sed -n 's|^ *"\(mac/.*\.m\)"$|lens/\1|p' lens/package.blood)
frameworks=$(sed -n 's/.*frameworks: \[\(.*\)\].*/\1/p' lens/package.blood | tr -d '",' | xargs -n1 printf ' -framework %s')
flags="-std=c23 -fobjc-arc -O2 -Wall -Wextra -Wno-unused-parameter -Wno-deprecated-declarations -Wno-missing-field-initializers -Ilens/mac"
rm -rf build/capture && mkdir build/capture
echo $files tools/lens_test/capture_test.m | xargs -n1 -P4 sh -c 'clang '"$flags"' -c "$0" -o "build/capture/$(basename "$0" .m).o" || exit 255'
clang build/capture/*.o -o build/capture_test $frameworks
[ -x build/stage ] && [ build/stage -nt tools/stage/main.swift ] || swiftc -O tools/stage/main.swift -o build/stage
[ build/clock.mov -nt tools/stage/main.swift ] || build/stage build/clock.mov 8
[ build/phone-wide.mov -nt tools/stage/main.swift ] || build/stage phone build/phone 10
work=$(mktemp -d)
disk=
trap '[ -z "$disk" ] || hdiutil detach -quiet -force "$disk"; rm -rf "$work"' EXIT
if [ "${1:-}" = load ]; then
    shift
    build/capture_test load "$work/out" "$@"
    exit
fi
hdiutil create -quiet -size 6m -fs HFS+ -volname ShotFull "$work/full.dmg"
mkdir "$work/disk"
hdiutil attach -quiet -nobrowse -mountpoint "$work/disk" "$work/full.dmg"
disk=$work/disk
if [ -n "${ONLY:-}" ]; then
    build/capture_test test "$work/out" "$disk"
    exit
fi
failed=0
# These measure time, so nothing runs beside them.
ONLY=killed,everything,move,area build/capture_test test "$work/out" || failed=1
ONLY=pointer,keys,locked,phone,tray,lists,states,bubble,sound,busy build/capture_test test "$work/beside" > "$work/beside.txt" 2>&1 &
beside=$!
ONLY=still,cancel,ends,disk,question build/capture_test test "$work/out" "$disk" || failed=1
wait $beside || failed=1
cat "$work/beside.txt"
exit $failed

#!/bin/sh
# Builds the capture half of `lens` with its test program and runs it. Opens small windows of its own
# for about a minute, records only those, and removes the recordings. The screen has to be unlocked.
#   scripts/test_capture.sh                 every check
#   ONLY=area,move scripts/test_capture.sh  only those, see the list at the end of capture_test.m
#   scripts/test_capture.sh load W H SECS   what recording a window of W by H points costs
set -eu
cd "$(dirname "$0")/.."
mkdir -p build
cc -std=c23 -fobjc-arc -O2 -Wall -Wextra -Wno-unused-parameter -Ilens/mac \
    lens/mac/host.m lens/mac/camera.m lens/mac/mic.m lens/mac/movie.m lens/mac/person.m lens/mac/phone.m lens/mac/pointer.m lens/mac/record.m lens/mac/stand_in.m lens/mac/tray.m \
    tools/lens_test/capture_test.m -o build/capture_test \
    -framework AppKit -framework AVFoundation -framework Accelerate -framework Carbon -framework CoreMedia -framework CoreMediaIO -framework CoreVideo \
    -framework Metal -framework QuartzCore -framework ScreenCaptureKit -framework VideoToolbox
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
hdiutil create -quiet -size 6m -fs HFS+ -volname VialFull "$work/full.dmg"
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
ONLY=pointer,keys,locked,phone,tray,lists,states,bubble,sound build/capture_test test "$work/beside" > "$work/beside.txt" 2>&1 &
beside=$!
ONLY=still,cancel,ends,disk build/capture_test test "$work/out" "$disk" || failed=1
wait $beside || failed=1
cat "$work/beside.txt"
exit $failed

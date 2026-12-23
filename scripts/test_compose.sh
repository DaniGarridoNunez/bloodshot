#!/bin/sh
# Builds the compositing half of lens with its test and runs every check. With arguments it only runs
# the test with those: `bench` for speed, `stills FOLDER` for pictures to look at.
set -eu
cd "$(dirname "$0")/.."
mkdir -p build
# Whatever the capture half is right now: it is linked, never called.
files=$(sed -n 's|^ *"\(mac/.*\.m\)"$|lens/\1|p' lens/package.blood)
frameworks=$(sed -n 's/.*frameworks: \[\(.*\)\].*/\1/p' lens/package.blood | tr -d '",' | xargs -n1 printf ' -framework %s')
flags="-std=c23 -fobjc-arc -O2 -Wall -Wextra -Wno-unused-parameter -Wno-deprecated-declarations -Wno-missing-field-initializers -Ilens/mac"
rm -rf build/compose && mkdir build/compose
echo $files tools/lens_test/compose_test.m | xargs -n1 -P4 sh -c 'clang '"$flags"' -c "$0" -o "build/compose/$(basename "$0" .m).o" || exit 255'
clang build/compose/*.o -o build/compose_test $frameworks
test $# -eq 0 || exec build/compose_test "$@"

# Speaking it takes as long as listening to it.
[ -f build/speech.wav ] || say -v Samantha -o build/speech.wav --data-format=LEF32@48000 \
    "Hello, and welcome. Today I will show you how the new editor works. First, open a recording. [[slnc 2500]] Then drag the edge of a clip to make it shorter, and press play. That is all there is to it."
take=$(mktemp -d "${TMPDIR:-/tmp}/bloodshot-take.XXXXXX")
trap 'rm -rf "$take"' EXIT
build/compose_test make "$take"
# These judge pixels, so they may share the machine. `play`, `spoken` and `unspoken` judge time and get it to
# themselves. The last mostly waits, so it goes along with the one before.
bad=0
running=""
for group in look behind ink loupe crop text caption callout movie rest late still odd voice song person face tone share join unjoined; do
    build/compose_test $group "$take" > "$take/$group.log" 2>&1 &
    running="$running $!"
done
for pid in $running; do wait "$pid" || bad=1; done
# Movies from elsewhere. Needs ffmpeg, and the encoder of the Mac, which refuses when too many want it.
{ scripts/movies.sh "$take/movies" && build/compose_test adopt "$take/movies"; } > "$take/adopt.log" 2>&1 || bad=1
for group in look behind ink loupe crop text caption callout movie rest late still odd voice song person face tone share join unjoined adopt; do cat "$take/$group.log"; done
build/compose_test play "$take" || bad=1
build/compose_test unspoken "$take" > "$take/unspoken.log" 2>&1 &
build/compose_test spoken "$take" || bad=1
wait $! || bad=1
cat "$take/unspoken.log"
exit $bad

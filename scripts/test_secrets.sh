#!/bin/sh
# Checks finding secrets and faces from pixels to covers. Draws recordings of a screen, from a display with two
# pixels to a point and from one with one. In the first film made-up keys, addresses and passwords are typed,
# scrolled, flicked past and dragged, in the second one drawn people are in a chat, a call and a photo, and in the
# third one somebody in a call looks away for seconds. Then it searches them and looks at every picture.
#   scripts/test_secrets.sh
#   scripts/test_secrets.sh <folder.bloodshot> <seconds>   prints what to cover in a real recording
set -eu
cd "$(dirname "$0")/.."
PATH="$PWD/.toolchain/blood:$PATH"
mkdir -p build
tool() { blood build tools.secrets_test.main -o build/secrets >/dev/null; }
if [ $# -gt 0 ]; then
    tool
    exec build/secrets "$@"
fi

work=$(mktemp -d "${TMPDIR:-/tmp}/bloodshot-secrets.XXXXXX")
trap 'rm -rf "$work"' EXIT
tool & all=$!
clang -std=c23 -fobjc-arc -O2 -Wall -Wextra -Wno-unused-parameter -Ilens/mac tools/secrets_test/screen.m lens/mac/person.m -o "$work/screen" \
    -framework AppKit -framework AVFoundation -framework CoreImage -framework CoreMedia -framework CoreVideo -framework Metal
wait $all

check() {
    folder="$work/$1$2"
    mkdir "$folder"
    "$work/screen" "$folder" $2 $1 $3
    build/secrets "$folder" $3 > "$folder/covers.txt"
    python3 - "$folder" $1 $2 $3 <<'P'
import sys
folder, film, scale, seconds = sys.argv[1:]
FPS, SECONDS = 60, int(seconds)
said, *covers = open(folder + "/covers.txt").read().splitlines()
covers = [tuple(map(float, c.split())) for c in covers]
seen = [tuple(map(float, l.split())) for l in open(folder + "/truth.txt")]
bad = 0
def check(ok, what):
    global bad
    bad += not ok
    print(("pass  " if ok else "FAIL  ") + what)
def hidden(s):
    f, x0, y0, x1, y1 = s
    return any(a <= f / FPS <= b and x <= x0 and y <= y0 and x + w > x1 - 1e-6 and y + h > y1 - 1e-6 for a, b, x, y, w, h, _ in covers)
def share(t): return sum(w * h for a, b, x, y, w, h, _ in covers if a <= t <= b)
bare = [s for s in seen if not hidden(s)]
shown = f"{len(bare)} of {len(seen)} {film} in {FPS * SECONDS} pictures can be seen {bare[:3] or ''}"
faces = {c[6] for c in covers}
print(f"{film} at {scale}x: {said[2:]}")
if film == "secrets":
    check(len(seen) > 2500 and not bare, shown)
    # Nothing moves then. The text itself fills a third of its covers.
    still = [share(t) for t in (0.5, 3.8, 6.8, 9.5, 12.5)]
    check(max(still) < 0.04, f"covers hide at most {max(still):.1%} of the picture while nothing moves")
    check(share(13.5) == 0, "the page without secrets has no cover")
    check(len(covers) < 50 and faces == {0}, f"{len(covers)} covers for {SECONDS} seconds, none for a face")
elif film == "turns":
    check(len(seen) > 600 and not bare, shown)
    wide = max(share(t) for t in (1, 4, 6.5, 7.5, 9.5))
    check(wide < 0.12, f"covers hide at most {wide:.1%} of the picture around one head")
    check(share(11.3) == 0, "no cover is left where the window closed")
    check(len(covers) < 20 and len(faces) == 1, f"{len(covers)} covers for {len(faces)} face in {SECONDS} seconds")
else:
    # Vision overlooks some faces of 24 pixels.
    check(len(seen) > 11000 and len(bare) < len(seen) * (0.001 if scale == "2" else 0.02), shown)
    chat, call = max(share(t) for t in (0.5, 3.3, 5.5)), max(share(t) for t in (7, 8, 9))
    check(chat < 0.03 and call < 0.12, f"covers hide at most {chat:.1%} of a chat and {call:.1%} of a call")
    check(share(12.5) == 0, "the colourful page without anybody has no cover")
    check(len(covers) < 220 and len(faces) < 75 and 0 not in faces, f"{len(covers)} covers for {len(faces)} faces in {SECONDS} seconds")
sys.exit(bad > 0)
P
}
# Two at a time: the larger film of one kind beside the smaller one of the other.
( bad=0; check secrets 2 15 || bad=1; check faces 1 13 || bad=1; check turns 1 12 || bad=1; exit $bad ) > "$work/one.txt" 2>&1 & one=$!
( bad=0; check faces 2 13 || bad=1; check secrets 1 15 || bad=1; exit $bad ) > "$work/two.txt" 2>&1 & two=$!
bad=0
wait $one || bad=1
wait $two || bad=1
cat "$work/one.txt" "$work/two.txt"
exit $bad

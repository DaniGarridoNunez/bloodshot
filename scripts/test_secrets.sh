#!/bin/sh
# Checks finding secrets from pixels to covers. Draws two recordings of a screen, from a display with two
# pixels to a point and from one with one, on which made-up keys, addresses and passwords are typed,
# scrolled, flicked past and dragged. Then it searches them and looks at every picture.
#   scripts/test_secrets.sh
#   scripts/test_secrets.sh <folder.vial> <seconds>   prints what to cover in a real recording
set -eu
cd "$(dirname "$0")/.."
PATH="$PWD/.toolchain/blood:$PATH"
mkdir -p build
tool() { blood build tools.secrets_test.main -o build/secrets >/dev/null; }
if [ $# -gt 0 ]; then
    tool
    exec build/secrets "$@"
fi

work=$(mktemp -d "${TMPDIR:-/tmp}/vial-secrets.XXXXXX")
trap 'rm -rf "$work"' EXIT
clang -std=c23 -fobjc-arc -O2 -Wall -Wextra -Wno-unused-parameter tools/secrets_test/screen.m -o "$work/screen" \
    -framework AppKit -framework AVFoundation -framework CoreMedia -framework CoreVideo
mkdir "$work/1" "$work/2"
tool & all=$!
for scale in 1 2; do "$work/screen" "$work/$scale" $scale & all="$all $!"; done
for p in $all; do wait "$p"; done

bad=0
for scale in 2 1; do
    build/secrets "$work/$scale" 15 > "$work/$scale/covers.txt"
    python3 - "$work/$scale" $scale <<'P' || bad=1
import sys
folder, scale = sys.argv[1:]
FPS, SECONDS = 60, 15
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
    return any(a <= f / FPS <= b and x <= x0 and y <= y0 and x + w > x1 - 1e-6 and y + h > y1 - 1e-6 for a, b, x, y, w, h in covers)
bare = [s for s in seen if not hidden(s)]
print(f"at {scale}x: {said[2:]}")
check(len(seen) > 2500 and not bare, f"{len(bare)} of {len(seen)} secrets in {FPS * SECONDS} pictures can be seen {bare[:3] or ''}")
def share(t): return sum(w * h for a, b, x, y, w, h in covers if a <= t <= b)
# Nothing moves then. The text itself fills a third of its covers.
still = [share(t) for t in (0.5, 3.8, 6.8, 9.5, 12.5)]
check(max(still) < 0.04, f"covers hide at most {max(still):.1%} of the picture while nothing moves")
check(share(13.5) == 0, "the page without secrets has no cover")
check(len(covers) < 50, f"{len(covers)} covers for {SECONDS} seconds")
sys.exit(bad > 0)
P
done
exit $bad

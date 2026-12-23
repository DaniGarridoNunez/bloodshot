#!/bin/sh
# Lets hands that press anything, anywhere, loose on the bar and on the editor of the real app, two of each
# at once. Vial must never crash, hang or complain, and every recording has to open afterwards. Works on a
# locked Mac.
#   scripts/test_hands.sh [<program>]
#   SEED=<n>  other hands. They are the same each time otherwise
#   WORK=<new folder>  keeps the scripts and the recordings there
set -eu
cd "$(dirname "$0")/.."
app=${1:-build/Vial.app/Contents/MacOS/Vial}
seed=${SEED:-1}
[ -x build/stage ] && [ build/stage -nt tools/stage/main.swift ] || swiftc -O tools/stage/main.swift -o build/stage
[ build/stage.mov -nt tools/stage/main.swift ] || build/stage build/stage.mov 5
[ build/phone-wide.mov -nt tools/stage/main.swift ] || build/stage phone build/phone 10
work=$(mktemp -d)
trap 'for p in $(jobs -p); do kill -9 $p 2>/dev/null || true; done; [ -n "${WORK:-}" ] && cp -R "$work" "$WORK"; rm -rf "$work"' EXIT
python3 - "$work/words.json" <<'P'
import json, sys
words = "Um, this is File. It records your screen, and you, uh, edit it by reading.".split()
json.dump({"language": "en-US", "words": [{"a": 0.5 + 0.4 * i, "b": 0.8 + 0.4 * i, "text": w, "sure": 0.9} for i, w in enumerate(words)]}, open(sys.argv[1], "w"))
P
# Starts Vial at home in $1 with the drive script $1/drive.
vial() {
    mkdir -p "$1/Library/Application Support/Vial"
    printf '{"deck":{"camera":"fake:camera","mic":"fake:mic"}}' > "$1/Library/Application Support/Vial/settings.json"
    HOME=$1 VIAL_FAKE="1 alone" VIAL_SCREEN=$PWD/build/stage.mov VIAL_PHONE=$PWD/build/phone VIAL_WORDS=$work/words.json VIAL_DRIVE=$1/drive "$app" 2>"$1/err.txt"
}
mkdir "$work/first"
printf '1.0 key Bar 13\n1.4 key Bar 13\n12.0 toggle\n14.0 quit\n' > "$work/first/drive"
vial "$work/first"
for n in 1 2; do
    mkdir "$work/bar$n" "$work/desk$n"
    cp -R "$work"/first/Movies/Vial/*.vial "$work/desk$n/Take.vial"
    python3 tools/hands/hands.py bar $((seed * 10 + n)) 30 > "$work/bar$n/drive"
    python3 tools/hands/hands.py desk $((seed * 10 + n)) 30 "$work/desk$n/Take.vial" > "$work/desk$n/drive"
done
bad=0
said() { if [ "$1" = 0 ]; then echo "pass  $2"; else echo "FAIL  $2"; bad=1; fi; }
run() { # <folder> <seconds>. A quit that nobody answers is a hang.
    vial "$1" & p=$!
    for _ in $(seq $(($2 * 4))); do kill -0 $p 2>/dev/null || break; sleep 0.25; done
    ! kill -9 $p 2>/dev/null || echo "It hangs." >> "$1/err.txt"
    wait $p && [ ! -s "$1/err.txt" ]
}
for hands in bar1 bar2 desk1 desk2; do (run "$work/$hands" 45 2>/dev/null; echo $? > "$work/$hands/ended") & done
wait
for hands in bar1 bar2 desk1 desk2; do
    read -r ended < "$work/$hands/ended"
    said "$ended" "$hands: $(wc -l < "$work/$hands/drive" | tr -d ' ') things done, and it quit when asked $(head -c 400 "$work/$hands/err.txt")"
done
# Each of them opens: the editor draws its picture.
mkdir "$work/after"
printf '0.5 key Bar 27\n' > "$work/after/drive"
i=0
for take in "$work"/*/Take.vial "$work"/bar*/Movies/Vial/*.vial; do
    [ -d "$take" ] || continue
    # The scripts split at spaces.
    ln -s "$take" "$work/after/$i.vial"
    i=$((i + 1))
    printf '%s open %s\n%s shot Desk %s\n%s key Desk 119 1\n' $((i * 2)) "$work/after/$((i - 1)).vial" $((i * 2)).9 "$work/after/$i.png" $((i * 2 + 1)).3 >> "$work/after/drive"
done
printf '%s quit\n' $((i * 2 + 2)) >> "$work/after/drive"
ended=0
run "$work/after" $((i * 2 + 12)) 2>/dev/null || ended=1
opened=0
for picture in "$work"/after/*.png; do [ ! -s "$picture" ] || opened=$((opened + 1)); done
[ $opened -eq $i ] || ended=1
said $ended "$opened of $i recordings open afterwards $(head -c 400 "$work/after/err.txt")"
exit $bad

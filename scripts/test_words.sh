#!/bin/sh
# Checks everything from the words in a recording to its captions, without the speech engine: helpers that
# hang and die, the real helper's own failures, and the way from a stand-in's words to an .srt file.
#   scripts/test_words.sh
#   scripts/test_words.sh <folder.vial> [<language>]   hears a real recording, writes its words.json and
#                                                      prints its captions
set -eu
cd "$(dirname "$0")/.."
PATH="$PWD/.toolchain/blood:$PATH"
work=$(mktemp -d "${TMPDIR:-/tmp}/vial-words.XXXXXX")
trap 'rm -rf "$work"' EXIT
mkdir -p build

helper() { swiftc -O -swift-version 6 -parse-as-library -target arm64-apple-macos26.0 mac/words/*.swift -o "$1"; }
captions() { blood build tools.words_test.main -o "$1" --dev >/dev/null; }

if [ $# -gt 0 ]; then
    helper "$work/vial-words" & captions "$work/captions"; wait $!
    "$work/captions" "$@"
    exit
fi

# How the engine's text becomes words.
split() {
    swiftc -swift-version 6 -parse-as-library mac/words/split.swift tools/words_test/split_test.swift -o "$work/split"
    "$work/split"
}

# The real helper as far as it gets without the engine, and that it never outlives who runs it.
real() {
    # Laid out like the app, where the helper has a folder of its own.
    mkdir -p "$work/real/noise.vial" "$work/real/Vial.app/Contents/MacOS" "$work/real/Vial.app/Contents/Helpers"
    helper "$work/real/Vial.app/Contents/Helpers/vial-words"
    [ -x build/stage ] || swiftc -O tools/stage/main.swift -o build/stage
    build/stage "$work/real/mute.mov" 1 >/dev/null
    python3 - "$work/real" <<'P'
import random, sys, wave
w = wave.open(sys.argv[1] + "/noise.wav", "wb")
w.setparams((1, 2, 16000, 0, "NONE", ""))
w.writeframes(random.Random(1).randbytes(2 * 16000 * 10) * 60)
P
    afconvert -f m4af -d aac "$work/real/noise.wav" "$work/real/noise.vial/screen.mov"
    cp "$work/hear_test" "$work/real/Vial.app/Contents/MacOS/"
    python3 - "$work/real" <<'P'
import subprocess, sys, time
dir = sys.argv[1]
noise = dir + "/noise.vial/screen.mov"
def start(*args):
    return subprocess.Popen(args, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
for movie, language, want in [
    (dir + "/mute.mov", "en-US", "This recording has no sound."),
    ("/nowhere.mov", "en-US", "The recording cannot be read."),
    (noise, "tlh", "macOS cannot write down Klingon yet."),
]:
    p = start(dir + "/Vial.app/Contents/Helpers/vial-words", movie, language)
    said = p.stdout.read()
    assert said == f"fail {want}\n" and p.wait(1) == 0, said
    print("ok  the real helper:", want)
# Ten minutes of noise keep any engine busy for a while.
host = start(dir + "/Vial.app/Contents/MacOS/hear_test", "run", dir + "/noise.vial")
time.sleep(1)
helper = subprocess.run(["pgrep", "-P", str(host.pid)], stdout=subprocess.PIPE, text=True).stdout.strip()
host.kill()
host.wait()
assert helper, "the helper does not run"
def runs():
    return subprocess.run(["ps", "-p", helper], stdout=subprocess.DEVNULL).returncode == 0
end = time.time() + 1
while runs() and time.time() < end: time.sleep(0.01)
assert not runs(), "the helper outlives Vial"
print("ok  the real helper goes when Vial is killed")
P
}

# The whole way as the editor goes it: hear, take out the fillers, lay out, write.
whole() {
    captions "$work/captions"
    mkdir "$work/demo.vial"
    echo '{"name":"demo","w":1600,"h":1000,"duration":30.0,"mic":true}' > "$work/demo.vial/take.json"
    # What follows second 20 is cut, what follows second 8 plays twice as fast, and a name is put right.
    echo '{"clips":[{"at":{"a":0,"b":8}},{"at":{"a":8,"b":20},"speed":2}],"captions":true,"fixes":[{"at":2.3,"text":"Vial."}]}' > "$work/demo.vial/edit.json"
    python3 - "$work/words.json" <<'P'
import json, sys
words, t = [], 1.0
for text in "Um, this is File. It records your screen, and you, uh, edit it by reading. | Cut a word and it is gone from the video. | | This is cut.".split():
    if text == "|":
        t += 3.0
        continue
    words.append({"a": round(t, 2), "b": round(t + 0.3, 2), "text": text, "sure": 0.9})
    t += 0.4
json.dump({"language": "en-US", "words": words}, open(sys.argv[1], "w"))
P
    VIAL_WORDS="$work/words.json" "$work/captions" "$work/demo.vial" > "$work/got.txt"
    cat > "$work/want.txt" <<'T'
phase 9
phase 8
phase 9
phase 5
28 words in en-US, 2 fillers
1.4 2.6 This is Vial.
2.6 7.4 It records your screen, / and you edit it by reading.
10.0 14.9 Cut a word and it is gone from the video.
1
00:00:00,800 --> 00:00:02,000
This is Vial.

2
00:00:02,000 --> 00:00:06,400
It records your screen,
and you edit it by reading.

3
00:00:08,000 --> 00:00:10,450
Cut a word and it is gone from the video.

T
    diff "$work/want.txt" "$work/got.txt"
    echo "ok  from a recording to captions and .srt"
}

clang -std=c23 -fobjc-arc -O2 -Wall -Wextra -Wno-unused-parameter -DPATIENCE=1 -Ilens/mac lens/mac/words.m \
    tools/words_test/hear_test.m -o "$work/hear_test" -framework AppKit -framework AVFoundation -framework CoreMedia
# A made up helper lies beside the program that runs it, so each of these has a folder of its own.
host() {
    mkdir "$work/$1"
    cp "$work/hear_test" "$work/$1/"
    "$work/$1/hear_test" "$1"
}
all=
for part in split real whole "host done" "host fails" "host stops" "host stand_in"; do
    ( $part ) > "$work/$part.txt" 2>&1 &
    all="$all $!"
done
bad=0
for p in $all; do wait "$p" || bad=1; done
cat "$work"/split.txt "$work"/host*.txt "$work"/real.txt "$work"/whole.txt
exit $bad

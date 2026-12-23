#!/bin/sh
# Checks everything from the words in a recording to its captions, without the speech engine: helpers that
# hang and die, the real helper's own failures, and the way from a stand-in's words to an .srt file and to the
# light on the words of an exported video. Works on a locked Mac. Needs ffmpeg and a built Bloodshot.app.
#   scripts/test_words.sh
#   scripts/test_words.sh <folder.bloodshot> [<language>]   hears a real recording, writes its words.json and
#                                                      prints its captions
set -eu
cd "$(dirname "$0")/.."
PATH="$PWD/.toolchain/blood:$PATH"
work=$(mktemp -d "${TMPDIR:-/tmp}/bloodshot-words.XXXXXX")
trap 'rm -rf "$work"' EXIT
mkdir -p build

helper() { swiftc -O -swift-version 6 -parse-as-library -target arm64-apple-macos26.0 mac/words/*.swift -o "$1"; }
captions() { blood build tools.words_test.main -o "$1" --dev >/dev/null; }

if [ $# -gt 0 ]; then
    helper "$work/bloodshot-words" & captions "$work/captions"; wait $!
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
    mkdir -p "$work/real/noise.bloodshot" "$work/real/Bloodshot.app/Contents/MacOS" "$work/real/Bloodshot.app/Contents/Helpers"
    helper "$work/real/Bloodshot.app/Contents/Helpers/bloodshot-words"
    [ -x build/stage ] || swiftc -O tools/stage/main.swift -o build/stage
    build/stage "$work/real/mute.mov" 1 >/dev/null
    python3 - "$work/real" <<'P'
import random, sys, wave
w = wave.open(sys.argv[1] + "/noise.wav", "wb")
w.setparams((1, 2, 16000, 0, "NONE", ""))
w.writeframes(random.Random(1).randbytes(2 * 16000 * 10) * 60)
P
    afconvert -f m4af -d aac "$work/real/noise.wav" "$work/real/noise.bloodshot/screen.mov"
    cp "$work/hear_test" "$work/real/Bloodshot.app/Contents/MacOS/"
    python3 - "$work/real" <<'P'
import subprocess, sys, time
dir = sys.argv[1]
noise = dir + "/noise.bloodshot/screen.mov"
def start(*args):
    return subprocess.Popen(args, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
for movie, language, want in [
    (dir + "/mute.mov", "en-US", "This recording has no sound."),
    ("/nowhere.mov", "en-US", "The recording cannot be read."),
    (noise, "tlh", "macOS cannot write down Klingon yet."),
]:
    p = start(dir + "/Bloodshot.app/Contents/Helpers/bloodshot-words", movie, language)
    said = p.stdout.read()
    assert said == f"fail {want}\n" and p.wait(1) == 0, said
    print("ok  the real helper:", want)
# Ten minutes of noise keep any engine busy for a while.
host = start(dir + "/Bloodshot.app/Contents/MacOS/hear_test", "run", dir + "/noise.bloodshot")
time.sleep(1)
helper = subprocess.run(["pgrep", "-P", str(host.pid)], stdout=subprocess.PIPE, text=True).stdout.strip()
host.kill()
host.wait()
assert helper, "the helper does not run"
def runs():
    return subprocess.run(["ps", "-p", helper], stdout=subprocess.DEVNULL).returncode == 0
end = time.time() + 1
while runs() and time.time() < end: time.sleep(0.01)
assert not runs(), "the helper outlives Bloodshot"
print("ok  the real helper goes when Bloodshot is killed")
P
}

# The whole way as the editor goes it: hear, take out the fillers, lay out, write.
whole() {
    captions "$work/captions"
    mkdir "$work/demo.bloodshot"
    echo '{"name":"demo","w":1600,"h":1000,"duration":30.0,"mic":true}' > "$work/demo.bloodshot/take.json"
    # What follows second 20 is cut, what follows second 8 plays twice as fast, and a name is put right.
    echo '{"clips":[{"at":{"a":0,"b":8}},{"at":{"a":8,"b":20},"speed":2}],"captions":true,"fixes":[{"at":2.3,"text":"Bloodshot."}]}' > "$work/demo.bloodshot/edit.json"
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
    BLOODSHOT_WORDS="$work/words.json" "$work/captions" "$work/demo.bloodshot" > "$work/got.txt"
    cat > "$work/want.txt" <<'T'
phase 9
phase 8
phase 9
phase 5
28 words in en-US, 2 fillers
1.4 2.6 This is Bloodshot.
2.6 7.4 It records your screen, / and you edit it by reading.
10.0 14.9 Cut a word and it is gone from the video.
1
00:00:00,800 --> 00:00:02,000
This is Bloodshot.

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

# The real app hears the words, puts captions on the video and exports. In the finished file the word in yellow
# has to be the one of its time, also past a cut and at twice the speed.
lit() {
    home=$work/lit
    take=$home/Movies/Bloodshot/said.bloodshot
    mkdir -p "$take" "$home/Library/Application Support/Bloodshot"
    echo '{"deck":{"camera":"","mic":""}}' > "$home/Library/Application Support/Bloodshot/settings.json"
    ffmpeg -v error -f lavfi -i color=0x808080:s=1600x1000:r=30:d=10 -f lavfi -i anullsrc=r=48000:cl=stereo -c:v hevc_videotoolbox -tag:v hvc1 -c:a aac -t 10 "$take/screen.mov"
    echo '{"name":"said","w":1600,"h":1000,"duration":10.0,"mic":true}' > "$take/take.json"
    echo '{"clips":[{"at":{"a":0,"b":4}},{"at":{"a":5,"b":10},"speed":2}],"look":{"backdrop":{"Color":{"rgb":0}}}}' > "$take/edit.json"
    python3 - "$home/words.json" <<'P'
import json, sys
words = [{"a": 0.6 + 0.5 * i, "b": 1.0 + 0.5 * i, "text": t, "sure": 0.9} for i, t in enumerate("These are the first words.".split())]
words += [{"a": 6 + 0.6 * i, "b": 6.5 + 0.6 * i, "text": t, "sure": 0.9} for i, t in enumerate("And these come after.".split())]
json.dump({"language": "en-US", "words": words}, open(sys.argv[1], "w"))
P
    cat > "$home/drive" <<D
1.0 open $take
2.4 size Desk 1360 860
2.8 click Desk 1298 82
3.2 click Desk 1190 139
5.2 shot Desk $home/desk.png
5.4 target $home/out.mp4
D
    HOME=$home BLOODSHOT_FAKE="1 alone" BLOODSHOT_WORDS=$home/words.json BLOODSHOT_DRIVE=$home/drive build/Bloodshot.app/Contents/MacOS/Bloodshot 2>"$home/err.txt" &
    app=$!
    for i in $(seq 60); do ffprobe -v error "$home/out.mp4" 2>/dev/null && break; sleep 0.5; done
    { kill -9 $app; wait $app; } 2>/dev/null || true
    [ -f "$home/out.mp4" ] || { echo "FAIL Bloodshot did not export"; cat "$home/err.txt"; return 1; }
    python3 - "$home/out.mp4" <<'P'
import subprocess, sys
FPS, W = 60, 400
# Yellow is what takes blue out of the grey. One number for each column of the caption's part of the picture.
raw = subprocess.check_output(["ffmpeg", "-v", "error", "-i", sys.argv[1], "-vf", f"extractplanes=u,crop=iw:ih/3:0:ih*2/3,scale={W}:1:flags=area", "-fps_mode", "passthrough", "-f", "rawvideo", "-pix_fmt", "gray", "-"])
rows = [[max(0, 126 - u) for u in raw[i:i + W]] for i in range(0, len(raw), W)]
assert abs(len(rows) - 6.5 * FPS) <= 1, f"{len(rows)} pictures"
def middle(row): return sum(x * y for x, y in enumerate(row)) / max(sum(row), 1)
for what, start, step, count in ("at the usual speed", 0.6, 0.5, 5), ("past a cut at twice the speed", 4.5, 0.3, 4):
    due = [start + step * i for i in range(count)]
    places = [middle(rows[round((t + step / 2) * FPS)]) for t in due]
    assert all(b - a > 10 for a, b in zip(places, places[1:])), f"the light does not go from word to word: {places}"
    def shown(i): return min(range(count), key=lambda w: abs(middle(rows[i]) - places[w]))
    late = []
    for w in range(1, count):
        first = next(i for i in range(round(due[w - 1] * FPS) + 5, len(rows)) if shown(i) == w)
        late.append(first / FPS - due[w])
    assert all(abs(l) < 1.01 / FPS for l in late), f"late by {late}"
    print(f"ok  {what} each word lights up in the file with its sound, at most {max(map(abs, late)) * 1000:.0f} ms off")
P
}

clang -std=c23 -fobjc-arc -O2 -Wall -Wextra -Wno-unused-parameter -DGIVE_UP=1 -Ilens/mac lens/mac/words.m \
    tools/words_test/hear_test.m -o "$work/hear_test" -framework AppKit -framework AVFoundation -framework CoreMedia
# A made up helper lies beside the program that runs it, so each of these has a folder of its own.
host() {
    mkdir "$work/$1"
    cp "$work/hear_test" "$work/$1/"
    "$work/$1/hear_test" "$1"
}
all=
for part in split real whole lit "host done" "host fails" "host stops" "host stand_in"; do
    ( $part ) > "$work/$part.txt" 2>&1 &
    all="$all $!"
done
bad=0
for p in $all; do wait "$p" || bad=1; done
cat "$work"/split.txt "$work"/host*.txt "$work"/real.txt "$work"/whole.txt "$work"/lit.txt
exit $bad

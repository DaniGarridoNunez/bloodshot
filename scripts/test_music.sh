#!/bin/sh
# Puts music under a recording with the real app, changes its mind, and quits: only the song it kept may be left
# in the folder. Then it opens the recording again, exports it, and reads the file back: the song has to be there,
# softer under the words than in the pause between them, and gone at the end. Works on a locked Mac and never makes
# a sound. Needs ffmpeg.
#   scripts/test_music.sh [<program>]
#   WORK=<new folder>  keeps everything there. It is deleted otherwise
set -eu
cd "$(dirname "$0")/.."
app=${1:-build/Bloodshot.app/Contents/MacOS/Bloodshot}
mkdir -p build
# With a pause of two and a half seconds after "recording".
[ -f build/speech.wav ] || say -v Samantha -o build/speech.wav --data-format=LEF32@48000 \
    "Hello, and welcome. Today I will show you how the new editor works. First, open a recording. [[slnc 2500]] Then drag the edge of a clip to make it shorter, and press play. That is all there is to it."
work=$(mktemp -d)
pid=
trap '[ -z "$pid" ] || { kill -9 $pid; wait $pid; } 2>/dev/null || true; [ -z "${WORK:-}" ] || cp -R "$work" "$WORK"; rm -rf "$work"' EXIT
take="$work/Movies/Bloodshot/Talk.bloodshot"
mkdir -p "$take" "$work/Library/Application Support/Bloodshot"
ffmpeg -v error -f lavfi -i testsrc2=s=1600x900:r=30:d=12 -i build/speech.wav -c:v hevc_videotoolbox -b:v 4M -tag:v hvc1 -c:a aac -ac 2 -af apad -t 12 "$take/screen.mov"
echo '{"name":"Talk","w":1600,"h":900,"scale":2,"duration":12,"mic":true}' > "$take/take.json"
echo '{"clips":[{"at":{"a":0,"b":12}}]}' > "$take/edit.json"
# A tone that no voice has, and one to be replaced.
ffmpeg -v error -f lavfi -i "sine=5000:d=5" -ac 2 -b:a 192k "$work/Morning_Light.mp3"
ffmpeg -v error -f lavfi -i "sine=9000:d=5" -ac 2 "$work/other.wav"
cat > "$work/drive" <<D
0.5 open $take
2.5 music $work/other.wav
4.0 music $work/Morning_Light.mp3
5.5 quit
D
run() { HOME=$work BLOODSHOT_FAKE=1 BLOODSHOT_DRIVE=$work/drive "$app" 2>>"$work/err.txt" & pid=$!; }
run
for i in $(seq 40); do kill -0 $pid 2>/dev/null || break; sleep 0.5; done
if kill -0 $pid 2>/dev/null; then echo "FAIL Bloodshot did not quit"; exit 1; fi
# Not in one run, because Bloodshot asks before it quits in the middle of an export.
printf '0.5 open %s\n2.5 target %s\n' "$take" "$work/out.mp4" > "$work/drive"
run
for i in $(seq 100); do ffprobe -v error "$work/out.mp4" 2>/dev/null && break; sleep 0.5; done
kill -0 $pid 2>/dev/null || echo "FAIL Bloodshot died"
cat "$work/err.txt"
python3 - "$work" "$take" <<'P'
import array, json, math, os, subprocess, sys
work, take, bad = sys.argv[1], sys.argv[2], 0
def check(ok, what):
    global bad
    bad += not ok
    print("ok  " if ok else "FAIL", what)
song = json.load(open(take + "/edit.json"))["music"]
check(song["name"] == "Morning_Light" and song["level"] == 1, f"the edit has the song: {song}")
kept = sorted(f for f in os.listdir(take) if f.startswith("music-"))
check(kept == [song["file"]] == ["music-2.mp3"], f"only that one is left in the folder: {kept}")
v = array.array("f", subprocess.check_output(["ffmpeg", "-v", "error", "-i", work + "/out.mp4", "-ac", "1", "-ar", "48000", "-f", "f32le", "-"]))
def tone(a, b, hz=5000):
    """Decibels of the tone from second `a` to `b`, in pieces that no slip of the phase gets into."""
    n, power = 2400, []
    for i in range(int(a * 48000), int(b * 48000) - n, n):
        re = sum(v[i + k] * math.cos(2 * math.pi * hz * k / 48000) for k in range(n))
        im = sum(v[i + k] * math.sin(2 * math.pi * hz * k / 48000) for k in range(n))
        power.append((re * re + im * im) * 4 / n / n)
    return 10 * math.log10(sum(power) / len(power) + 1e-12)
under, pause, end = tone(2, 5), tone(7.5, 8), tone(11.8, 12)
check(abs(pause - under - 12) < 1.5, f"the song is at {under:.1f} dB under the words and at {pause:.1f} dB in the pause")
check(end < under - 12, f"it has faded to {end:.1f} dB at the end")
check(tone(2, 5, 9000) < under - 15, "nothing is heard of the other one")
sys.exit(bad > 0)
P

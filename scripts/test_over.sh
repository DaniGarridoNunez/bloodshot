#!/bin/sh
# Opens a recording in the real app, speaks over its middle for three seconds, cuts away a second before that, says
# it all in pictures, exports, and reads the file back: the voice has to be where the edit says, in step with the
# picture it was spoken to, the microphone of the recording silent under it, and the Mac's sound softer. The
# microphone is a fake one that beeps, so nobody has to speak, and nothing is heard. Works on a locked Mac. Needs ffmpeg.
#   scripts/test_over.sh [<program>]
#   WORK=<new folder>  keeps everything there. It is deleted otherwise
set -eu
cd "$(dirname "$0")/.."
app=${1:-build/Bloodshot.app/Contents/MacOS/Bloodshot}
work=$(mktemp -d)
pid=
trap '[ -z "$pid" ] || { kill -9 $pid; wait $pid; } 2>/dev/null || true; [ -z "${WORK:-}" ] || cp -R "$work" "$WORK"; rm -rf "$work"' EXIT
take="$work/Movies/Bloodshot/Tour.bloodshot"
mkdir -p "$take" "$work/Library/Application Support/Bloodshot"
echo '{"deck":{"camera":"","mic":"fake:mic"}}' > "$work/Library/Application Support/Bloodshot/settings.json"
# The Mac plays 3000 Hz all the time, and somebody hums at 5000 Hz.
ffmpeg -v error -f lavfi -i testsrc2=s=1600x900:r=30:d=12 -f lavfi -i "sine=3000:r=48000:d=12" -f lavfi -i "sine=5000:r=48000:d=12" \
    -map 0 -map 1 -map 2 -c:v hevc_videotoolbox -b:v 4M -tag:v hvc1 -c:a aac -b:a 160k -ac 2 "$take/screen.mov"
echo '{"name":"Tour","w":1600,"h":900,"scale":2,"duration":12,"system":true,"mic":true}' > "$take/take.json"
# Shift and the right arrow go on by a second, V speaks, the space bar ends it, X cuts away what is before.
cat > "$work/drive" <<D
0.5 open $take
2.4 key Desk 63273
2.6 key Desk 63235 2
2.7 key Desk 63235 2
2.8 key Desk 63235 2
2.9 key Desk 63235 2
3.0 shot Desk $work/before.png
3.4 key Desk 118
4.3 shot Desk $work/count.png
7.6 shot Desk $work/speaking.png
8.6 key Desk 32
9.6 shot Desk $work/said.png
9.8 key Desk 63273
9.9 key Desk 63235 2
10.0 key Desk 120
10.8 shot Desk $work/cut.png
11.4 quit
D
run() { HOME=$work BLOODSHOT_FAKE=1 BLOODSHOT_DRIVE=$work/drive "$app" 2>>"$work/err.txt" & pid=$!; }
run
for i in $(seq 50); do kill -0 $pid 2>/dev/null || break; sleep 0.5; done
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
edit = json.load(open(take + "/edit.json"))
voice, clip = edit["overs"][0], edit["clips"][0]
check(len(edit["overs"]) == 1 and abs(voice["at"] - 4) < 0.02 and 2.6 < voice["length"] < 3.6, f"the edit has the voice: {voice}")
check(len(edit["clips"]) == 1 and abs(clip["at"]["a"] - 1) < 0.02, f"a second is cut away before it: {clip}")
kept = sorted(f for f in os.listdir(take) if f.startswith("over-"))
check(kept == ["over-1.m4a"], f"its file is in the folder: {kept}")
def sound(path): return array.array("f", subprocess.check_output(["ffmpeg", "-v", "error", "-i", path, "-ac", "1", "-ar", "48000", "-f", "f32le", "-"]))
def tone(v, a, b, hz):
    """Decibels of the tone from second `a` to `b`, in pieces that no slip of the phase gets into."""
    n, power = 1200, []
    for i in range(int(a * 48000), int(b * 48000) - n, n):
        re = sum(v[i + k] * math.cos(2 * math.pi * hz * k / 48000) for k in range(n))
        im = sum(v[i + k] * math.sin(2 * math.pi * hz * k / 48000) for k in range(n))
        power.append((re * re + im * im) * 4 / n / n)
    return 10 * math.log10(sum(power) / len(power) + 1e-12)
out, spoken = sound(work + "/out.mp4"), sound(take + "/over-1.m4a")
start = voice["at"] - clip["at"]["a"]
end = start + voice["part"]["b"] - voice["part"]["a"]
def beeps(v, a, b):
    """The seconds at which a beep begins. In a millisecond the two tones of the recording come to nothing."""
    n, first, list = 48, int(a * 48000), []
    level = [math.hypot(sum(v[i + k] * math.cos(2 * math.pi * k / 48) for k in range(n)), sum(v[i + k] * math.sin(2 * math.pi * k / 48) for k in range(n))) for i in range(first, int(b * 48000) - n, 24)]
    on, top = False, max(level)
    for i, x in enumerate(level):
        if x > top / 2 and not on: list.append((first + i * 24) / 48000)
        on = x > top / 2 or on and x > top / 4
    return list
# One that was sounding already when the voice began has no beginning.
said, heard = [b for b in beeps(spoken, 0, voice["length"]) if b > 0.03], beeps(out, start, end)
off = [min(abs(start + a - b) for b in heard) for a in said]
check(len(said) >= 2 and max(off) < 0.005, f"{len(said)} beeps are heard where they were said, at most {max(off, default=9) * 1000:.1f} ms away")
before, under, after = (tone(out, a, b, 5000) for a, b in [(1, start - 0.5), (start + 0.3, end - 0.3), (end + 1.5, end + 3)])
check(under < before - 50 and abs(after - before) < 1, f"the microphone is at {before:.1f} dB before it, {under:.1f} dB under it and {after:.1f} dB after it")
before, after = (tone(out, a, b, 3000) for a, b in [(1, start - 0.8), (end + 1.5, end + 3)])
under = tone(out, start + said[1] - 0.05, start + said[1] + 0.15, 3000)
check(under < before - 15 and abs(after - before) < 1, f"the Mac's sound is at {before:.1f} dB before it, {under:.1f} dB under a word and {after:.1f} dB after it")
sys.exit(bad > 0)
P

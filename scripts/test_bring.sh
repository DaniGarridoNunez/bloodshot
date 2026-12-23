#!/bin/sh
# Opens movies that Bloodshot did not record with the real app: stops one half way, tries one without a picture, opens
# one and cuts, zooms and exports it, and puts another one behind it. Then it reads everything back: every frame of
# the export has to show the picture of its time, the beeps have to be where the cut left them, the movies have to
# be as they were, and the list may hold only the one that was opened. Works on a locked Mac. Needs ffmpeg.
#   scripts/test_bring.sh [<program>]
#   WORK=<new folder>  keeps everything there. It is deleted otherwise
set -eu
cd "$(dirname "$0")/.."
app=${1:-build/Bloodshot.app/Contents/MacOS/Bloodshot}
work=$(mktemp -d)
pid=
trap '[ -z "$pid" ] || { kill -9 $pid; wait $pid; } 2>/dev/null || true; [ -z "${WORK:-}" ] || cp -R "$work" "$WORK"; rm -rf "$work"' EXIT
scripts/movies.sh "$work/films"
mv "$work/films/plain.mp4" "$work/films/Launch.mp4"
before=$(cd "$work/films" && shasum Launch.mp4 turned.mov onekey.mp4 sound.mp4)
mkdir -p "$work/Library/Application Support/Bloodshot" "$work/trash"
echo '{"deck":{"camera":"","mic":""},"look":{"backdrop":{"Color":{"rgb":0}},"pad":0,"radius":0,"shadow":0}}' > "$work/Library/Application Support/Bloodshot/settings.json"
cat > "$work/drive" <<D
0.8 open $work/films/onekey.mp4
1.6 shot Bar $work/1-opening.png
1.7 key Bar 27
2.2 shot Bar $work/2-stopped.png
2.4 open $work/films/sound.mp4
3.0 shot Bar $work/3-no-picture.png
3.2 key Bar 13
3.4 open $work/films/Launch.mp4
5.0 size Desk 1360 860
5.4 key Desk 63273
5.6 key Desk 63235 2
5.8 key Desk 115
6.0 key Desk 63235 2
6.2 key Desk 115
6.4 click Desk 345 737
6.6 key Desk 127
7.0 key Desk 63273
7.1 key Desk 63235 2
7.2 key Desk 63235 2
7.4 key Desk 122
8.4 shot Desk $work/4-edited.png
8.6 add $work/films/turned.mov
9.0 shot Desk $work/5-adding.png
13.0 shot Desk $work/6-added.png
13.2 target $work/out.mp4
D
HOME=$work BLOODSHOT_TRASH=$work/trash BLOODSHOT_FAKE=1 BLOODSHOT_DRIVE=$work/drive "$app" 2>"$work/err.txt" &
pid=$!
sleep 14
for i in $(seq 60); do ffprobe -v error "$work/out.mp4" 2>/dev/null && break; sleep 0.5; done
kill -0 $pid 2>/dev/null || echo "FAIL Bloodshot died"
cat "$work/err.txt"
[ "$before" = "$(cd "$work/films" && shasum Launch.mp4 turned.mov onekey.mp4 sound.mp4)" ] && echo "ok   the movies are as they were" || { echo "FAIL a movie was changed"; exit 1; }
python3 - "$work" <<'P'
import array, glob, json, math, subprocess, sys
work, bad = sys.argv[1], 0
def check(ok, what):
    global bad
    bad += not ok
    print("ok  " if ok else "FAIL", what)
names = [d.split("/")[-1] for d in glob.glob(f"{work}/Movies/Bloodshot/*")]
check(names == ["Launch.bloodshot"], f"only the one that was opened is in the list: {names}")
def load(name): return json.load(open(f"{work}/Movies/Bloodshot/Launch.bloodshot/{name}.json"))
take, edit = load("take"), load("edit")
parts = [(p["at"]["a"], p["at"]["b"]) for p in take["parts"]]
check((take["name"], take["source"], take["w"], take["h"], take["mic"], take["system"]) == ("Launch", "Movie", 1728, 1116, True, False), f"it is a recording with sound, called {take['name']}")
check([p["source"] for p in take["parts"]] == ["Movie"] * 2 and all(abs(b - a - 6) < 0.03 for a, b in parts), f"the other one is behind it: {parts}")
clips = [(c["at"]["a"], c["at"]["b"]) for c in edit["clips"]]
gone = sum(b - a for a, b in parts) - sum(b - a for a, b in clips)
check(len(clips) == 3 and 0.9 < gone < 1.1, f"a second is cut out: {[(round(a, 2), round(b, 2)) for a, b in clips]}")
zooms = [(z["at"]["a"], z["at"]["b"]) for z in edit["zooms"]]
check(len(zooms) == 1 and "At" in edit["zooms"][0]["focus"], f"a zoom that holds a spot, {zooms}")
def source(t):
    for a, b in clips:
        if t < b - a - 1e-6: return a + t
        t -= b - a
    return clips[-1][1]
def output(s):
    at = 0
    for a, b in clips:
        if a <= s < b: return at + s - a
        at += b - a
def shown(t):
    """What the clock said in the movie that is on screen at output second `t`."""
    s = source(t)
    return s - next(a for a, b in reversed(parts) if s >= a)
def clock(name):
    out = subprocess.check_output([sys.executable, "tools/stage/read.py", name, "0.1527777", "0.1418979", "0.6944444", "0.7162041"], text=True)
    return [(float(t), None if c == "-" else float(c)) for t, c in (l.split() for l in out.splitlines())]
read = clock(f"{work}/out.mp4")
length = sum(b - a for a, b in clips)
check(abs(read[-1][0] + 1 / 60 - length) < 0.03, f"the export is {read[-1][0] + 1 / 60:.2f} s long")
far = [(t, c) for t, c in read if not any(a - 1 < source(t) < b + 1 for a, b in zooms)]
wrong = [(t, c, round(shown(t), 3)) for t, c in far if c is None or not -0.002 < shown(t) - c < 0.0195]
check(len(far) > 400 and not wrong, f"{len(far)} frames of it are away from the zoom, each the picture of its time {wrong[:5] or ''}")
v = array.array("f", subprocess.check_output(["ffmpeg", "-v", "error", "-i", f"{work}/out.mp4", "-ac", "1", "-ar", "48000", "-f", "f32le", "-"]))
heard, quiet = [], 0
for i, x in enumerate(v):
    if abs(x) > 0.05:
        if quiet > 4800: heard.append(i / 48000)
        quiet = 0
    else: quiet += 1
due = [t for t in (output(a + s) for a, _ in parts for s in range(6)) if t]
check(len(heard) == len(due) and all(abs(a - b) < 0.005 for a, b in zip(heard, due)), f"it beeps at {[round(t, 3) for t in heard]} s, due at {[round(t, 3) for t in due]}")
sys.exit(bad > 0)
P

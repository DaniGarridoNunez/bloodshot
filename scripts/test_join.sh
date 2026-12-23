#!/bin/sh
# Records a clock with the real app, records more of it from the plus on the timeline, drags the new part before
# the old one, splits it, exports, and reads the finished file back: every frame has to show the picture of its
# time. The folder has to hold one recording, and what was recorded for it has to be gone.
# Works on a locked Mac, with a movie in place of the screen.
#   scripts/test_join.sh [<program>]
#   WORK=<new folder>  keeps everything there. It is deleted otherwise
set -eu
cd "$(dirname "$0")/.."
app=${1:-build/Bloodshot.app/Contents/MacOS/Bloodshot}
mkdir -p build
[ -x build/stage ] && [ build/stage -nt tools/stage/main.swift ] || swiftc -O tools/stage/main.swift -o build/stage
[ build/clock.mov -nt tools/stage/main.swift ] || build/stage build/clock.mov 8
work=$(mktemp -d)
pid=
trap '[ -z "$pid" ] || { kill -9 $pid; wait $pid; } 2>/dev/null || true; [ -z "${WORK:-}" ] || cp -R "$work" "$WORK"; rm -rf "$work"' EXIT
mkdir -p "$work/Library/Application Support/Bloodshot" "$work/trash"
echo '{"deck":{"camera":"","mic":"fake:mic"},"look":{"backdrop":{"Color":{"rgb":0}},"pad":0,"radius":0,"shadow":0}}' > "$work/Library/Application Support/Bloodshot/settings.json"
printf '0 864 900 move\n' > "$work/pointer"
cat > "$work/drive" <<D
1.0 key Bar 13
1.4 key Bar 13
4.6 toggle
6.6 key Desk 97
7.2 shot Desk $work/1-menu.png
7.4 click Desk 1200 652
8.6 shot Bar $work/2-bar.png
8.8 key Bar 13
9.2 key Bar 13
14.0 toggle
15.0 shot Desk $work/3-back.png
17.0 shot Desk $work/4-joined.png
17.2 drag Desk 1000 734 300 734 1.2
17.7 shot Desk $work/5-carried.png
19.4 shot Desk $work/6-moved.png
19.5 key Desk 63235 2
19.6 key Desk 97
19.8 key Desk 115
20.0 target $work/out.mp4
D
HOME=$work BLOODSHOT_TRASH=$work/trash BLOODSHOT_FAKE=1 BLOODSHOT_SCREEN=$PWD/build/clock.mov BLOODSHOT_POINTER=$work/pointer BLOODSHOT_DRIVE=$work/drive "$app" 2>"$work/err.txt" &
pid=$!
sleep 20.5
for i in $(seq 40); do ffprobe -v error "$work/out.mp4" 2>/dev/null && break; sleep 0.5; done
kill -0 $pid 2>/dev/null || echo "FAIL Bloodshot died"
python3 - "$work" <<'P'
import glob, json, subprocess, sys
work, bad = sys.argv[1], 0
def check(ok, what):
    global bad
    bad += not ok
    print("ok  " if ok else "FAIL", what)
dirs = glob.glob(f"{work}/Movies/Bloodshot/*.bloodshot")
check(len(dirs) == 1, f"one recording is left: {[d.split('/')[-1] for d in dirs]}")
old = sorted(json.load(open(f))["duration"] for f in glob.glob(f"{work}/trash/*.bloodshot/take.json"))
check(len(old) == 2, f"both that it was made of are in the Trash, {[round(d, 2) for d in old]} s")
def load(name): return json.load(open(f"{dirs[0]}/{name}.json"))
def clock(name):
    out = subprocess.check_output([sys.executable, "tools/stage/read.py", name, "0.1527777", "0.1418979", "0.6944444", "0.7162041"], text=True)
    return [(float(t), None if c == "-" else float(c)) for t, c in (l.split() for l in out.splitlines())]
take, edit = load("take"), load("edit")
clips = [(c["at"]["a"], c["at"]["b"]) for c in edit["clips"]]
parts = [(p["at"]["a"], p["at"]["b"]) for p in take["parts"]]
check(len(clips) == 3, f"a key does its work with the menu of the plus open: the new part is split at {clips[0][1] - clips[0][0]:.2f} s")
if len(clips) == 3 and clips[0][1] == clips[1][0]: clips[:2] = [(clips[0][0], clips[1][1])]
check(len(parts) == 2 and clips == parts[::-1], f"the new part is whole and stands first: {[(round(a, 2), round(b, 2)) for a, b in clips]}")
def source(t):
    for a, b in clips:
        if t < b - a - 1e-6: return a + t
        t -= b - a
    return clips[-1][1]
film = [(t, c) for t, c in clock(f"{dirs[0]}/screen.mov") if c is not None]
read = clock(f"{work}/out.mp4")
check(abs(read[-1][0] + 1 / 60 - sum(b - a for a, b in clips)) < 0.03, f"the file is as long as both, {read[-1][0] + 1 / 60:.2f} s")
def due(t): return max((at, c) for at, c in film if at <= t)[1]
seen = [(source(t), c) for t, c in read if c is not None]
# The times are printed to 0.1 ms.
wrong = [(round(t, 3), c, due(t)) for t, c in seen if c not in (due(max(t - 0.0005, 0)), due(t + 0.0005))]
check(len(seen) > 0.98 * len(read) and not wrong, f"{len(seen)} of {len(read)} frames show the clock, each the very picture of its time {wrong[:5] or ''}")
sys.exit(bad > 0)
P

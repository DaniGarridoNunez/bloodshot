#!/bin/sh
# Records a clock with the real app, cuts the pause with T, hides the clock for a moment with H, a drag and
# "Only for a moment from here", crops the picture to the clock's window with R and a rough drag, exports,
# and reads the finished file back: it has to show that window and nothing else, the frames in the cover
# must not give the clock away, and every
# other frame has to show the time that the edit gives it.
# Works on a locked Mac, with a movie in place of the screen.
#   scripts/test_edit.sh [<program>]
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
mkdir -p "$work/Library/Application Support/Bloodshot"
echo '{"deck":{"camera":"","mic":""},"look":{"backdrop":{"Color":{"rgb":0}},"pad":0,"radius":0,"shadow":0}}' > "$work/Library/Application Support/Bloodshot/settings.json"
# Two moves with a pause between them. A click would make a zoom.
printf '0 700 900 move\n0.5 900 700 move\n6.4 900 700 move\n6.9 700 900 move\n' > "$work/pointer"
cat > "$work/drive" <<D
1.0 key Bar 13
1.4 key Bar 13
9.8 toggle
11.4 size Desk 1360 860
11.8 key Desk 116
12.4 key Desk 63273
12.6 key Desk 63235 2
13.0 key Desk 104
13.2 drag Desk 181 474 869 559 0.4
13.9 click Desk 1198 225
14.2 shot Desk $work/desk.png
14.4 key Desk 63273
14.6 key Desk 114
15.2 drag Desk 266 150 782 491 0.4
15.8 shot Desk $work/crop.png
16.0 key Desk 13
16.8 shot Desk $work/cropped.png
17.0 target $work/out.mp4
D
HOME=$work BLOODSHOT_FAKE=1 BLOODSHOT_SCREEN=$PWD/build/clock.mov BLOODSHOT_POINTER=$work/pointer BLOODSHOT_DRIVE=$work/drive "$app" 2>"$work/err.txt" &
pid=$!
sleep 17
for i in $(seq 40); do ffprobe -v error "$work/out.mp4" 2>/dev/null && break; sleep 0.5; done
kill -0 $pid 2>/dev/null || echo "FAIL Bloodshot died"
python3 - "$work" <<'P'
import glob, json, subprocess, sys
work, bad = sys.argv[1], 0
def check(ok, what):
    global bad
    bad += not ok
    print("ok  " if ok else "FAIL", what)
def load(name): return json.load(open(glob.glob(f"{work}/Movies/Bloodshot/*/{name}.json")[0]))
# Where the clock's window lies in the picture, as shares of it.
WINDOW = (0.1527777, 0.1418979, 0.6944444, 0.7162041)
def clock(name, x, y, w, h):
    """The (frame time, clock) pairs of a video with the window at a place. None is a frame in which nobody can read it."""
    out = subprocess.check_output([sys.executable, "tools/stage/read.py", glob.glob(f"{work}/{name}")[0], *map(str, (x, y, w, h))], text=True)
    return [(float(t), None if c == "-" else float(c)) for t, c in (l.split() for l in out.splitlines())]

take, edit = load("take"), load("edit")
clips = [(c["at"]["a"], c["at"]["b"]) for c in edit["clips"]]
gone = take["duration"] - sum(b - a for a, b in clips)
check(any(a < 0.1 and b > 0.6 for a, b in clips) and any(a < 6.3 and b > 7 for a, b in clips), f"both moves of the pointer are kept: {[(round(a, 1), round(b, 1)) for a, b in clips]}")
check(1 < gone < 5, f"the pause between them is cut, {gone:.1f} of {take['duration']:.1f} s")
def source(t):
    for a, b in clips:
        if t < b - a - 1e-6: return a + t
        t -= b - a
    return clips[-1][1]
film = [(t, c) for t, c in clock("Movies/Bloodshot/*/screen.mov", *WINDOW) if c is not None]
crop = edit["crop"]
off = [round(a * s) for a, s in zip((crop["x"] - WINDOW[0], crop["y"] - WINDOW[1], crop["x"] + crop["w"] - WINDOW[0] - WINDOW[2], crop["y"] + crop["h"] - WINDOW[1] - WINDOW[3]), (take["w"], take["h"]) * 2)]
check(all(0 <= o <= 2 for o in off[:2]) and all(-2 <= o <= 0 for o in off[2:]), f"the frame settled on the window's edges, {off} pixels off, none of them outside")
read = clock("out.mp4", (WINDOW[0] - crop["x"]) / crop["w"], (WINDOW[1] - crop["y"]) / crop["h"], WINDOW[2] / crop["w"], WINDOW[3] / crop["h"])
def picture(name, t, filters=""):
    """The picture at `t`, 811 by 540 pixels of three bytes each."""
    return subprocess.check_output(["ffmpeg", "-v", "error", "-ss", str(t), "-i", glob.glob(f"{work}/{name}")[0], "-frames:v", "1", "-vf", filters + "scale=811:540:flags=area,format=rgb24", "-f", "rawvideo", "-"])
part = f"crop={round(crop['w'] * take['w'])}:{round(crop['h'] * take['h'])}:{round(crop['x'] * take['w'])}:{round(crop['y'] * take['h'])}:exact=1,"
# The clock is at the edge, so both have to be of the same moment, and a busy Mac does not film all of them.
at, moment = next((t, c) for t, c in read if t >= 0.5 and c is not None)
shown, due_there = picture("out.mp4", at - 0.002), picture("Movies/Bloodshot/*/screen.mov", next(t for t, c in film if c == moment) - 0.002, part)
def far(places):
    apart = [abs(shown[i * 3 + c] - due_there[i * 3 + c]) for i in places for c in range(3)]
    return sum(apart) / len(apart)
all_round = [y * 811 + x for y in range(540) for x in ((0, 1, 809, 810) if 1 < y < 538 else range(811))]
size = subprocess.check_output(["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries", "stream=width,height", "-of", "csv=p=0", f"{work}/out.mp4"], text=True).strip().split(",")
check(abs(int(size[0]) / int(size[1]) - crop["w"] * take["w"] / (crop["h"] * take["h"])) < 0.003, f"the video has the shape of the crop, {size[0]} x {size[1]}")
check(far(range(811 * 540)) < 2 and far(all_round) < 4, f"it shows that part of the recording and nothing of the rest, {far(range(811 * 540)):.1f} of 255 apart, {far(all_round):.1f} along its edges")
check(abs(read[-1][0] + 1 / 60 - sum(b - a for a, b in clips)) < 0.03, f"the file is as long as the edit, {read[-1][0] + 1 / 60:.2f} s")
cover = edit["covers"][0]["at"]
inside = [c for t, c in read if cover["a"] + 0.02 < source(t) < cover["b"] - 0.02]
# It fades in before its time and out after it.
outside = [(source(t), c) for t, c in read if not cover["a"] - 0.2 < source(t) < cover["b"] + 0.2]
check(len(inside) > 60 and all(c is None for c in inside), f"nobody can read the clock in the {len(inside)} frames under the cover")
seen = [(t, c) for t, c in outside if c is not None]
check(len(seen) > 60 and len(seen) > 0.98 * len(outside), f"it is there in {len(seen)} of the {len(outside)} other frames")
def due(t):
    """What the clock says in the last picture recorded by `t`."""
    return max((at, c) for at, c in film if at <= t)[1]
# The times are printed to 0.1 ms.
wrong = [(round(t, 3), c, due(t)) for t, c in seen if c not in (due(max(t - 0.0005, 0)), due(t + 0.0005))]
check(not wrong, f"each of them shows the very picture of its time {wrong[:5] or ''}")
sys.exit(bad > 0)
P

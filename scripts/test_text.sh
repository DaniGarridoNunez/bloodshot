#!/bin/sh
# Records with the real app, writes two letters with W at 1 s and draws an arrow with P at 2 s, exports, and
# finds both in the finished file, where and when the edit has them. As covers do, they arrive in the third
# of a second before their time, the arrow from its tail to its head, and fade after it.
# Works on a locked Mac, with a movie in place of the screen.
#   scripts/test_text.sh [<program>]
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
# A click would make a zoom.
printf '0 700 900 move\n' > "$work/pointer"
cat > "$work/drive" <<D
1.0 key Bar 13
1.4 key Bar 13
8.0 toggle
9.6 size Desk 1360 860
9.8 focus Desk
10.0 key Desk 63273
10.1 key Desk 63235 2
10.3 key Desk 119
10.4 click Desk 165 325
10.6 type Desk Hi
10.8 key Desk 13
11.2 key Desk 63235 2
11.4 key Desk 112
11.5 drag Desk 735 433 524 378 0.3
12.2 shot Desk $work/desk.png
12.4 target $work/out.mp4
D
HOME=$work BLOODSHOT_FAKE=1 BLOODSHOT_SCREEN=$PWD/build/clock.mov BLOODSHOT_POINTER=$work/pointer BLOODSHOT_DRIVE=$work/drive "$app" 2>"$work/err.txt" &
pid=$!
sleep 13
for _ in $(seq 60); do ffprobe -v error "$work/out.mp4" 2>/dev/null && break; sleep 0.5; done
kill -0 $pid 2>/dev/null || echo "FAIL Bloodshot died"
python3 - "$work" <<'P'
import glob, json, subprocess, sys
work, bad = sys.argv[1], 0
def check(ok, what):
    global bad
    bad += not ok
    print("ok  " if ok else "FAIL", what)
notes = json.load(open(glob.glob(f"{work}/Movies/Bloodshot/*/edit.json")[0]))["callouts"]
check([list(c["says"]) for c in notes] == [["Text"], ["Arrow"]], f"the edit has a text and an arrow: {notes}")
(text, arrow), (words, line) = [c["at"] for c in notes], [list(c["says"].values())[0]["0"] for c in notes]
check(words["words"] == "Hi", "the text says what was typed")
check(all(abs(at["a"] - t) < 0.02 and abs(at["b"] - at["a"] - 3) < 0.02 for at, t in ((text, 1), (arrow, 2))), f"they last three seconds from the playhead on: {text}, {arrow}")

W, H = 432, 280
raw = subprocess.check_output(["ffmpeg", "-v", "error", "-i", f"{work}/out.mp4", "-vf", f"scale={W}:{H}:flags=area,format=rgb24", "-f", "rawvideo", "-"])
rate = subprocess.check_output(["ffprobe", "-v", "error", "-select_streams", "v", "-show_entries", "stream=r_frame_rate", "-of", "csv=p=0", f"{work}/out.mp4"], text=True)
rate = eval(rate.strip().strip(","))
size = W * H * 3
def found(t, like, x0, y0, x1, y1):
    """The box around the pixels of a colour in a part of the frame at `t`, in parts of the frame."""
    at, xs, ys = round(t * rate) * size, [], []
    for y in range(int(y0 * H), int(y1 * H)):
        for x in range(int(x0 * W), int(x1 * W)):
            i = at + (y * W + x) * 3
            if like(raw[i], raw[i + 1], raw[i + 2]): xs.append(x); ys.append(y)
    return (min(xs) / W, min(ys) / H, (max(xs) + 1) / W, (max(ys) + 1) / H) if xs else None
# The desktop is light, but not that light.
white = lambda r, g, b: min(r, g, b) > 238
red = lambda r, g, b: r > 200 and g < 130 and b < 130
near = lambda a, b, by=0.012: abs(a - b) < by
# The desktop left of the window, and the empty foot of the window.
plate = lambda t: found(t, white, 0, 0.25, 0.15, 0.75)
drawn = lambda t: found(t, red, 0.4, 0.55, 0.85, 0.78)
end = len(raw) / size / rate
box = plate(text["a"] + 1.5)
check(box and near((box[0] + box[2]) / 2, words["x"]) and near((box[1] + box[3]) / 2, words["y"]), f"the text is around {words['x']:.3f}, {words['y']:.3f} in the file: {box}")
steps = [i / 20 for i in range(int(end * 20))]
sure = [t for t in steps if text["a"] < t < text["b"]]
check(len(sure) > 50 and all(plate(t) == box for t in sure), f"and does not move in {len(sure)} frames")
check(not any(plate(t) for t in steps if not text["a"] - 0.36 < t < text["b"] + 0.25), "it is not there before or after its time")
box = drawn(arrow["a"] + 1.5)
ends = (min(line["x"], line["to_x"]), max(line["x"], line["to_x"]))
check(box and near(box[0], ends[0]) and near(box[2], ends[1]), f"the arrow goes from {line['x']:.3f} to {line['to_x']:.3f} in the file: {box}")
young = drawn(arrow["a"] - 0.24)
check(young and near(young[2], box[2]) and young[0] > box[0] + 0.05, f"it is drawn from its tail on: {young}")
sure = [t for t in steps if arrow["a"] < t < arrow["b"]]
check(len(sure) > 50 and all(drawn(t) == box for t in sure), f"and whole in {len(sure)} frames")
check(not any(drawn(t) for t in steps if not arrow["a"] - 0.36 < t < arrow["b"] + 0.25), "it is not there before or after its time")
sys.exit(bad > 0)
P
[ ! -s "$work/err.txt" ] || { cat "$work/err.txt"; exit 1; }

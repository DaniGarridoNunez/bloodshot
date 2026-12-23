#!/bin/sh
# The first start of the real app, by somebody who only clicks what stands out: Record, Stop, Export, Export, and the
# answer of the save panel. Nothing is set before. macOS has a question as soon as they click Record, and the countdown
# begins anew once it is answered. The file has to be a finished video. Works on a locked Mac.
#   scripts/test_first.sh [<program>]
#   WORK=<new folder>  keeps everything there. It is deleted otherwise
set -eu
cd "$(dirname "$0")/.."
app=${1:-build/Bloodshot.app/Contents/MacOS/Bloodshot}
mkdir -p build
[ -x build/stage ] && [ build/stage -nt tools/stage/main.swift ] || swiftc -O tools/stage/main.swift -o build/stage
[ build/clock.mov -nt tools/stage/main.swift ] || build/stage build/clock.mov 8
work=$(mktemp -d)
pid=
trap 'kill -9 $pid 2>/dev/null || true; [ -z "${WORK:-}" ] || cp -R "$work" "$WORK"; rm -rf "$work"' EXIT
printf '0 864 900 move\n1.4 864 900 move\n2.2 558 370 move\n2.4 558 370 down\n2.5 558 370 up\n' > "$work/pointer"
cat > "$work/drive" <<E
0.8 shot Bar $work/bar.png
1.0 click Bar 459 28
1.9 shot Bar $work/held.png
1.9 shot Tip $work/tip.png
9.2 click Bar -48 24
10.8 shot Desk $work/desk.png
11.0 click Desk 1300 26
11.8 shot Desk $work/panel.png
12.0 click Desk 1269 280
12.4 target $work/out.mp4
E
HOME=$work BLOODSHOT_FAKE="1 question=1.2-2.2" BLOODSHOT_SCREEN=$PWD/build/clock.mov BLOODSHOT_POINTER=$work/pointer BLOODSHOT_DRIVE=$work/drive "$app" 2>"$work/err.txt" &
pid=$!
sleep 12
for i in $(seq 40); do ffprobe -v error "$work/out.mp4" 2>/dev/null && break; sleep 0.5; done
kill -0 "$pid" 2>/dev/null || echo "FAIL Bloodshot died"
python3 - "$work" <<'P'
import glob, json, subprocess, sys
work, bad = sys.argv[1], 0
def check(ok, what):
    global bad
    bad += not ok
    print("ok  " if ok else "FAIL", what)
def load(name): return json.load(open(glob.glob(f"{work}/Movies/Bloodshot/*/{name}.json")[0]))
def asked(kind, what):
    out = subprocess.check_output(["ffprobe", "-v", "error", "-select_streams", kind, "-show_entries", f"stream={what}", "-of", "csv=p=0", f"{work}/out.mp4"], text=True)
    return out.strip().rstrip(",").split(",")
take, edit = load("take"), load("edit")
w, h = map(int, asked("v:0", "width,height"))
length = float(asked("v:0", "duration")[0])
check(h == 1080 and w > h, f"four clicks and Save make a video of {w}x{h}")
check(abs(length - take["duration"]) < 0.03 and 3.5 < length < 5.5, f"of all that was recorded once macOS had its answer, {length:.1f} s")
check(len(edit["zooms"]) == 1, "with a zoom to the only click")
def pixel(t, x, y):
    return tuple(subprocess.check_output(["ffmpeg", "-v", "error", "-ss", str(t), "-i", f"{work}/out.mp4", "-frames:v", "1", "-vf", f"crop=2:2:iw*{x}:ih*{y},scale=1:1", "-f", "rawvideo", "-pix_fmt", "rgb24", "-"]))
wide, near = pixel(0.5, 0.01, 0.5), pixel(length - 1, 0.01, 0.5)
check(max(abs(a - b) for a, b in zip(wide, near)) > 12, f"the backdrop at the left edge {wide} makes way for the picture {near}")
sys.exit(bad > 0)
P

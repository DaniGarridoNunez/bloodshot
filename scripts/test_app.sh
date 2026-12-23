#!/bin/sh
# Uses the real app from the first key to the finished file, twice at once, and reads the results back.
# Works on a locked Mac, with a movie in place of the screen and made up devices.
#   clock   records a clock, cuts out its third second with the right button and exports. Every frame has to show the right time
#   zoom    records two clicks and exports. The video has to zoom in on them by itself
#   scripts/test_app.sh [<program>]
#   WORK=<new folder>  keeps everything there. It is deleted otherwise
set -eu
cd "$(dirname "$0")/.."
app=${1:-build/Bloodshot.app/Contents/MacOS/Bloodshot}
mkdir -p build
[ -x build/stage ] && [ build/stage -nt tools/stage/main.swift ] || swiftc -O tools/stage/main.swift -o build/stage
[ build/clock.mov -nt tools/stage/main.swift ] || build/stage build/clock.mov 8
work=$(mktemp -d)
pids=
trap 'for p in $pids; do kill -9 $p 2>/dev/null || true; done; [ -z "${WORK:-}" ] || cp -R "$work" "$WORK"; rm -rf "$work"' EXIT

# Starts Bloodshot at home in $1 with the settings $2 and the made up devices $3. The script and the pointer are in that
# folder.
bloodshot() {
    mkdir -p "$1/Library/Application Support/Bloodshot"
    printf '%s' "$2" > "$1/Library/Application Support/Bloodshot/settings.json"
    HOME=$1 BLOODSHOT_FAKE="$3" BLOODSHOT_SCREEN=$PWD/build/clock.mov BLOODSHOT_POINTER=$1/pointer BLOODSHOT_DRIVE=$1/drive "$app" 2>"$1/err.txt" &
    pids="$pids $!"
}
mkdir "$work/clock" "$work/zoom"
printf '0 864 900 move\n' > "$work/clock/pointer"
# Two of these keys are Right with Shift, which steps a second. The click is on Delete, in the menu that the right
# button opens.
cat > "$work/clock/drive" <<E1
1.0 key Bar 13
1.4 key Bar 13
6.0 toggle
8.0 key Desk 63235 2
8.1 key Desk 63235 2
8.3 key Desk 115
8.5 key Desk 63235 2
8.7 key Desk 115
9.3 shot Desk $work/clock/menu.png
9.4 click Desk 820 719
9.6 shot Desk $work/clock/desk.png
9.9 target $work/clock/out.mp4
E1
printf '0 864 900 move\n1.4 864 900 move\n2.2 558 370 move\n2.4 558 370 down\n2.5 558 370 up\n3.2 700 430 move\n3.4 700 430 down\n3.5 700 430 up\n' > "$work/zoom/pointer"
cat > "$work/zoom/drive" <<E2
1.0 key Bar 13
1.4 key Bar 13
7.0 toggle
9.0 target $work/zoom/out.mp4
E2
plain='"look":{"backdrop":{"Color":{"rgb":0}},"pad":0,"radius":0,"shadow":0}'
bloodshot "$work/clock" "{\"deck\":{\"camera\":\"\",\"mic\":\"fake:mic\"},$plain}" "right=9:720,737"
bloodshot "$work/zoom" '{"deck":{"camera":"fake:camera","mic":""}}' 1
sleep 10
for i in $(seq 100); do
    for w in clock zoom; do [ -f "$work/$w/done" ] || { ffprobe -v error "$work/$w/out.mp4" 2>/dev/null && : > "$work/$w/done"; }; done
    [ -f "$work/clock/done" ] && [ -f "$work/zoom/done" ] && break
    sleep 0.5
done
for p in $pids; do kill -0 "$p" 2>/dev/null || echo "FAIL Bloodshot died"; done
python3 - "$work" <<'P'
import glob, json, subprocess, sys
work, bad = sys.argv[1], 0
def check(ok, what):
    global bad
    bad += not ok
    print("ok  " if ok else "FAIL", what)
def load(w, name): return json.load(open(glob.glob(f"{work}/{w}/Movies/Bloodshot/*/{name}.json")[0]))
def seconds(w, kind):
    return float(subprocess.check_output(["ffprobe", "-v", "error", "-select_streams", kind, "-show_entries", "stream=duration", "-of", "csv=p=0", f"{work}/{w}/out.mp4"]).split()[0])

take, edit = load("clock", "take"), load("clock", "edit")
clips = [(c["at"]["a"], c["at"]["b"]) for c in edit["clips"]]
check(len(clips) == 2 and abs(clips[0][1] - 2) < 0.02 and abs(clips[1][0] - 3) < 0.02, f"the third second is cut out: {clips}")
kept = sum(b - a for a, b in clips)
check(abs(seconds("clock", "v:0") - kept) < 0.03 and abs(seconds("clock", "a:0") - kept) < 0.06, f"{kept:.2f} s of picture and sound")
def clock(name):
    """The (frame time, clock) pairs of a video of the clock."""
    out = subprocess.check_output([sys.executable, "tools/stage/read.py", glob.glob(f"{work}/clock/{name}")[0], "0.1527777", "0.1418979", "0.6944444", "0.7162041"], text=True)
    return [(float(t), float(c)) for t, c in (l.split() for l in out.splitlines()) if c != "-"]
film, read = clock("Movies/Bloodshot/*/screen.mov"), clock("out.mp4")
# The last one is held until the end, so it may show less than its time.
early = max(abs(c - film[0][1] - at) for at, c in film[:-1])
check(early < 0.018, f"every recorded picture is at its own moment, at most {1000 * early:.0f} ms off")
check(len(read) > 0.98 * 60 * kept, f"the clock can be read in {len(read)} frames")
# A busy Mac drops frames while recording. The export has to show the last one before each moment.
off = []
for t, c in read:
    source = t if t < 2 - 1e-6 else t + 1
    off.append(abs(c - max(x for at, x in film if at <= source + 0.009)))
check(max(off) < 0.018, f"every frame shows its time, at most {1000 * max(off):.0f} ms off")
gaps = [b[0] - a[0] for a, b in zip(film, film[1:])]
print("    ", f"recording dropped {sum(round(g * 60) - 1 for g in gaps)} of {round(film[-1][0] * 60)} frames, longest wait {1000 * max(gaps):.0f} ms")

edit = load("zoom", "edit")
zooms = [(round(z["at"]["a"], 1), round(z["at"]["b"], 1), z["level"]) for z in edit["zooms"]]
check(len(zooms) == 1 and zooms[0][0] < 2.4 < zooms[0][1], f"one zoom around both clicks: {zooms}")
def pixel(t, x, y):
    """The colour at a share of the frame at `t`."""
    p = subprocess.check_output(["ffmpeg", "-v", "error", "-ss", str(t), "-i", f"{work}/zoom/out.mp4", "-frames:v", "1", "-vf", f"crop=2:2:iw*{x}:ih*{y},scale=1:1", "-f", "rawvideo", "-pix_fmt", "rgb24", "-"])
    return tuple(p)
wide, near = pixel(0.5, 0.02, 0.5), pixel(3.0, 0.02, 0.5)
check(max(abs(a - b) for a, b in zip(wide, near)) > 12, f"the backdrop at the left edge {wide} makes way for the picture {near}")
check(abs(seconds("zoom", "v:0") - load("zoom", "take")["duration"]) < 0.03, "all of it is exported")
# The lights on the clock behind the drawn person count thirtieths of a second.
camera = glob.glob(f"{work}/zoom/Movies/Bloodshot/*/camera.mov")[0]
times = [float(t.strip(",")) for t in subprocess.check_output(["ffprobe", "-v", "error", "-show_entries", "frame=pts_time", "-of", "csv=p=0", camera], text=True).split()]
lights = subprocess.check_output(["ffmpeg", "-v", "error", "-i", camera, "-fps_mode", "passthrough", "-vf", "crop=144:144:258:562,scale=4:4:flags=area", "-f", "rawvideo", "-pix_fmt", "gray", "-"])
counts = [int("".join(str(int(v > 90)) for v in lights[i:i + 16]), 2) for i in range(0, len(lights), 16)]
off = max(abs((c - counts[0]) % 65536 / 30 - (t - times[0])) for c, t in zip(counts, sorted(times)))
# About 130 on a quiet Mac. The person is drawn on the processor, so a busy one has fewer.
check(len(counts) == len(times) > 60 and off < 0.005, f"{len(counts)} pictures of the camera, each at its moment, at most {1000 * off:.1f} ms off")
sys.exit(bad > 0)
P

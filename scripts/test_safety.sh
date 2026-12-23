#!/bin/sh
# Records in the real app and ends it three hard ways: Quit from a script, Quit as the Mac asks for it,
# and a kill. Each time the recording has to be whole after the next launch. A fourth one cannot be saved
# when it ends, so Bloodshot has to stay until it can. Works on a locked Mac, with a movie in place of the
# screen and made up devices in place of the real ones.
#   scripts/test_safety.sh [<program>]
#   WORK=<new folder>  keeps the recordings there. They are deleted otherwise
#   KEEP=<file.png>    writes what the bar shows after the kill there
set -eu
cd "$(dirname "$0")/.."
app=${1:-build/Bloodshot.app/Contents/MacOS/Bloodshot}
[ -x build/stage ] || swiftc -O tools/stage/main.swift -o build/stage
[ build/stage.mov -nt tools/stage/main.swift ] || build/stage build/stage.mov 5
work=$(mktemp -d)
pids=
trap 'for p in $pids; do kill -9 $p 2>/dev/null || true; done; [ -n "${WORK:-}" ] && cp -R "$work" "$WORK"; rm -rf "$work"' EXIT
cat > "$work/record" <<'S'
1.0 key Bar 13
1.4 key Bar 13
S
printf '6.0 quit\n' | cat "$work/record" - > "$work/quit"
printf '6.0 quit\n9.0 key Desk 104\n10.8 quit\n' | cat "$work/record" - > "$work/refused"
printf '1.5 shot Bar %s\n2.0 key Bar 27\n2.5 quit\n' "$work/after.png" > "$work/after"

# Starts Bloodshot at home in $1 with the drive script $2.
bloodshot() {
    mkdir -p "$1/Library/Application Support/Bloodshot"
    [ -f "$1/Library/Application Support/Bloodshot/settings.json" ] ||
        printf '{"deck":{"camera":"fake:camera","mic":"fake:mic"}}' > "$1/Library/Application Support/Bloodshot/settings.json"
    HOME=$1 BLOODSHOT_FAKE=1 BLOODSHOT_SCREEN=$PWD/build/stage.mov BLOODSHOT_DRIVE=$2 "$app" 2>"$1/err.txt" &
    pid=$!
    pids="$pids $pid"
}
bad=0
# Says whether the one recording under $2 is whole and lasts from $3 to $4 seconds.
whole() {
    set -- "$1" "$2"/Movies/Bloodshot/*.bloodshot "$3" "$4"
    if python3 - "$2" "$3" "$4" <<'P'
import json, os, struct, subprocess, sys
dir, least, most = sys.argv[1], float(sys.argv[2]), float(sys.argv[3])
files = sorted(os.listdir(dir))
print("   ", " ".join(files))
assert "draft.json" not in files and "events.part" not in files, "left over files"
take = json.load(open(dir + "/take.json"))
def seconds(f):
    return float(subprocess.check_output(["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", f"{dir}/{f}"]))
screen, camera = seconds("screen.mov"), seconds("camera.mov")
rows = struct.unpack_from("<Q", open(dir + "/events.bin", "rb").read(), 8)[0]
print(f"    take {take['duration']:.2f} s, screen {screen:.2f} s, camera {camera:.2f} s from {take['cam_start']:.2f} s, {rows} events")
assert least <= take["duration"] <= most and abs(screen - take["duration"]) < 0.1, "wrong length"
assert take["cam_w"] and take["system"] and take["mic"] and rows, "something is missing"
assert json.load(open(dir + "/edit.json"))["clips"], "no edit"
P
    then echo "ok   $1"; else echo "FAIL $1"; bad=1; fi
}

bloodshot "$work/a" "$work/quit"; a=$pid
bloodshot "$work/b" "$work/record"; b=$pid
bloodshot "$work/c" "$work/record"; c=$pid
bloodshot "$work/d" "$work/refused"; d=$pid
sleep 4
chmod 555 "$work"/d/Movies/Bloodshot/*.bloodshot
sleep 2
osascript -l JavaScript -e "ObjC.import('AppKit'); \$.NSRunningApplication.runningApplicationWithProcessIdentifier($b).terminate" >/dev/null
kill -9 $c
sleep 3
if kill -0 $d 2>/dev/null && ! ls "$work"/d/Movies/Bloodshot/*/take.json >/dev/null 2>&1; then echo "ok   Bloodshot does not quit before it could save"
else echo "FAIL Bloodshot quit, or saved where it may not"; bad=1; fi
chmod 755 "$work"/d/Movies/Bloodshot/*.bloodshot
for p in $a $b; do if kill -0 $p 2>/dev/null; then echo "FAIL still running"; bad=1; fi; done
whole "Quit" "$work/a" 3 5
whole "Quit from the Mac" "$work/b" 3 5
bloodshot "$work/c" "$work/after"
wait $pid || true
whole "killed, then opened again" "$work/c" 2 5
wait $d || true
whole "saved once it could be" "$work/d" 3 5
[ -z "${KEEP:-}" ] || cp "$work/after.png" "$KEEP"
exit $bad

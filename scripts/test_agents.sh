#!/bin/sh
# Plays two sessions as an agent's program would, with the real server over a pipe, and reads the results back.
#   alone   every tool on a recording of a clock. Pictures and the finished file have to show the right times and
#           nothing of what is hidden, nor may the picture in the Finder. Two exports at the same time are two
#           files, and one that nobody waits for any more leaves none
#   along   the same recording is open in the real app: a change arrives, Undo takes it back, and what both do at
#           the same time is all kept, also while an agent is stuck
# Works on a locked Mac.
#   scripts/test_agents.sh [<program>]
#   WORK=<new folder>  keeps everything there. It is deleted otherwise
set -eu
cd "$(dirname "$0")/.."
app=${1:-build/Bloodshot.app/Contents/MacOS/Bloodshot}
mkdir -p build
[ -x build/stage ] && [ build/stage -nt tools/stage/main.swift ] || swiftc -O tools/stage/main.swift -o build/stage
[ -f build/clock.mov ] || build/stage build/clock.mov 8
work=$(mktemp -d)
pids=
trap 'for p in $pids; do kill $p 2>/dev/null || true; done; [ -z "${WORK:-}" ] || cp -R "$work" "$WORK"; rm -rf "$work"' EXIT
for w in alone along; do mkdir -p "$work/$w/Movies/Bloodshot/Clock.bloodshot"; done
one=$work/alone/Movies/Bloodshot/Clock.bloodshot
# A voice that says nothing from second 2.5 to 4.8.
ffmpeg -v error -i build/clock.mov -f lavfi -i "aevalsrc='0.4*sin(1500*t)*not(between(t,2.5,4.8))':d=8:s=48000" -c:v copy -c:a aac "$one/screen.mov"
echo '{"name":"Clock","w":3456,"h":2234,"scale":2,"duration":8.0,"mic":true,"created_ms":1766448000000}' > "$one/take.json"
echo '{"clips":[{"at":{"a":0,"b":8}}]}' > "$one/edit.json"
cp "$one/"* "$work/along/Movies/Bloodshot/Clock.bloodshot/"

for w in alone along; do python3 tools/agent.py $w "$app" "$work/$w" > "$work/$w.txt" 2>&1 & pids="$pids $!"; done
bad=0
for p in $pids; do wait $p || bad=1; done
cat "$work/alone.txt" "$work/along.txt"
exit $bad

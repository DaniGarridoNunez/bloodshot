#!/bin/sh
# Makes the pictures of the README with the real app, from a drawn screen and a drawn camera.
# Works on a locked Mac. Needs ffmpeg and ImageMagick.
#   scripts/pictures.sh [<program>]
#   KEEP=<folder>  puts the recording there as well, to look at
#
# macOS draws the glass behind the bar, and no window's own pixels have it. A blurred backdrop lies
# behind the bar instead.
set -eu
cd "$(dirname "$0")/.."
app=${1:-build/Vial.app/Contents/MacOS/Vial}
[ -x build/stage ] && [ build/stage -nt tools/stage/main.swift ] || swiftc -O tools/stage/main.swift -o build/stage
[ build/demo.txt -nt tools/stage/demo.py ] || python3 tools/stage/demo.py > build/demo.txt
[ build/demo.mov -nt tools/stage/main.swift ] || build/stage build/demo.mov 18 build/demo.txt
work=$(mktemp -d)
pid=
trap '[ -z "$pid" ] || { kill -9 $pid; wait $pid; } 2>/dev/null || true; rm -rf "$work"' EXIT
mkdir -p "$work/Library/Application Support/Vial" docs/pictures
echo '{"deck":{"camera":"fake:camera","mic":"fake:mic"}}' > "$work/Library/Application Support/Vial/settings.json"
cat > "$work/drive" <<D
1.0 shot Bar $work/bar.png
1.2 key Bar 13
1.6 key Bar 13
4.0 shot Bar $work/capsule.png
19.5 toggle
21.0 size Desk 1360 860
21.5 move Desk 700 300
23.0 shot Desk $work/editor.png
23.2 target $work/out.mp4
D
HOME=$work VIAL_FAKE=1 VIAL_SCREEN=$PWD/build/demo.mov VIAL_POINTER=$PWD/build/demo.txt VIAL_DRIVE=$work/drive "$app" 2>"$work/err.txt" &
pid=$!
sleep 25
for i in $(seq 60); do ffprobe -v error "$work/out.mp4" 2>/dev/null && break; sleep 0.5; done
cat "$work/err.txt"
cd "$work"
round() { # <picture> <width> <radius>
    magick "$1" -resize "$2x" "$1"
    corner=$(magick identify -format "%[fx:w-1],%[fx:h-1]" "$1")
    magick "$1" \( +clone -fill black -colorize 100 -fill white -draw "roundrectangle 0,0,$corner,$3,$3" -alpha off \) -alpha off -compose copy_opacity -composite "$1"
}
for t in 1.0 5.0 10.0; do ffmpeg -v error -y -ss $t -i out.mp4 -frames:v 1 $t.png; round $t.png 440 8; done
magick -background none 1.0.png 5.0.png 10.0.png +smush 20 video.png
round editor.png 1360 14
magick -size 1360x220 -define gradient:angle=115 gradient:'#3c3a7e-#b87a7c' bars.png
round bars.png 1360 14
magick bars.png \( bar.png -resize 60% \) -gravity west -geometry +80+0 -composite \( capsule.png -resize 60% \) -gravity east -geometry +80+0 -composite bars.png
cd "$OLDPWD"
for p in editor video bars; do magick "$work/$p.png" -strip -define webp:quality=88 "docs/pictures/$p.webp"; done
[ -z "${KEEP:-}" ] || { mkdir -p "$KEEP"; cp "$work"/*.png "$work/out.mp4" "$KEEP"; cp -R "$work"/Movies/Vial/*.vial "$KEEP"; }
ls -la docs/pictures

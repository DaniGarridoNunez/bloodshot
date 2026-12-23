#!/bin/sh
# Makes the pictures of the README with the real app, from the page and the person in tools/demo.
# Needs ffmpeg, ImageMagick, an unlocked Mac and permission to record the screen. Keep the pointer away from the bar.
#   scripts/pictures.sh [<program>]
#   KEEP=<folder>  puts the recording there as well, to look at
#
# macOS draws the glass of the bar, and no window's own pixels have it. So tools/demo/glass photographs the bar on
# the real screen, with nothing in the picture but the app and a backdrop.
set -eu
cd "$(dirname "$0")/.."
app=${1:-build/Bloodshot.app/Contents/MacOS/Bloodshot}
if [ ! build/demo.mov -nt tools/demo/main.swift ] || [ ! build/demo.mov -nt tools/demo/pancakes.jpg ]; then
    swiftc -O tools/demo/main.swift -o build/demo
    build/demo tools/demo/pancakes.jpg build/demo.mov build/demo.txt
fi
swiftc -O tools/demo/glass/main.swift -o build/glass
work=$(mktemp -d)
pid=
trap '[ -z "$pid" ] || { kill -9 $pid; wait $pid; } 2>/dev/null || true; rm -rf "$work"' EXIT
mkdir -p "$work/Library/Application Support/Bloodshot" docs/pictures
echo '{"deck":{"camera":"fake:camera","mic":"fake:mic"}}' > "$work/Library/Application Support/Bloodshot/settings.json"
start() {
    HOME=$work BLOODSHOT_FAKE=1 BLOODSHOT_SCREEN=$PWD/build/demo.mov BLOODSHOT_CAMERA=$PWD/tools/demo/person.mp4 \
        BLOODSHOT_POINTER=$PWD/build/demo.txt BLOODSHOT_DRIVE=$work/drive "$app" 2>>"$work/err.txt" &
    pid=$!
}
# Somebody who has just opened the app has the keys in the bar, and the glass is clear. Later it is dark.
for t in 0.5 0.8 1.1 1.4 1.7 2.0 2.3; do echo "$t focus Bar"; done > "$work/drive"
printf '3.0 key Bar 13\n3.4 key Bar 13\n' >> "$work/drive"
start
sleep 1
build/glass tools/demo/glass/ribbons.svg $pid 0.9 "$work/bar.png" 5.2 "$work/capsule.png"
kill -9 $pid; wait $pid 2>/dev/null || true
rm -rf "$work/Movies"
cat > "$work/drive" <<D
1.2 key Bar 13
1.6 key Bar 13
19.5 toggle
21.0 size Desk 1360 860
21.5 click Desk 1197 217
22.0 click Desk 1163 310
22.5 move Desk 700 300
24.0 shot Desk $work/editor.png
24.2 target $work/out.mp4
D
start
sleep 26
for i in $(seq 60); do ffprobe -v error "$work/out.mp4" 2>/dev/null && break; sleep 0.5; done
cat "$work/err.txt"
cd "$work"
round() { # <picture> <width> <radius>
    magick "$1" -resize "$2x" "$1"
    corner=$(magick identify -format "%[fx:w-1],%[fx:h-1]" "$1")
    magick "$1" \( +clone -fill black -colorize 100 -fill white -draw "roundrectangle 0,0,$corner,$3,$3" -alpha off \) -alpha off -compose copy_opacity -composite "$1"
}
for t in 1.0 5.0 10.0; do ffmpeg -v error -y -ss $t -i out.mp4 -frames:v 1 $t.png; round $t.png 660 12; done
magick -background none 1.0.png 5.0.png 10.0.png +smush 30 video.png
round editor.png 2040 21
# The bar and the camera, and below them the bar while it records. It is in the middle of the screen, near the bottom.
part() { # <picture> <out> <height> <from the left> <from the bottom>, in points
    magick "$1" -gravity southwest -crop "2320x$(($3 * 2))+$(($4 * 2))+$(($5 * 2))" +repage -resize 2040x "$2"
    round "$2" 2040 21
}
part bar.png ready.png 430 520 30
part capsule.png live.png 110 230 75
magick -background none ready.png live.png -smush 24 bars.png
cd "$OLDPWD"
for p in editor video bars; do magick "$work/$p.png" -strip -define webp:quality=93 -define webp:use-sharp-yuv=true "docs/pictures/$p.webp"; done
icon="$(xcode-select -p)/../Applications/Icon Composer.app/Contents/Executables/ictool"
for look in Default Dark; do
    "$icon" "$PWD/mac/Bloodshot.icon" --export-image --output-file "$work/$look.png" --platform macOS --rendition $look --width 512 --height 512 --scale 1 >/dev/null
    magick "$work/$look.png" -resize 256x -strip -define webp:quality=92 "docs/pictures/icon-$(echo $look | tr DE de).webp"
done
[ -z "${KEEP:-}" ] || { mkdir -p "$KEEP"; cp "$work"/*.png "$work/out.mp4" "$KEEP"; cp -R "$work"/Movies/Bloodshot/*.bloodshot "$KEEP"; }
ls -la docs/pictures

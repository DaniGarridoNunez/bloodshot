#!/bin/sh
# Makes the movies that people might bring, out of the clock that tools/stage draws, for scripts/test_bring.sh and
# `compose_test adopt`. Each shows the time in its own pixels, and beeps for 100 ms at each whole second. Needs ffmpeg.
#   scripts/movies.sh <folder>
set -eu
cd "$(dirname "$0")/.."
to=$1
mkdir -p build "$to"
[ -x build/stage ] && [ build/stage -nt tools/stage/main.swift ] || swiftc -O tools/stage/main.swift -o build/stage
[ build/clock.mov -nt tools/stage/main.swift ] || build/stage build/clock.mov 8
make() { ffmpeg -v error -y "$@"; }
# What a Mac shows, as a film in HDR has it: white at 203 nits, in the wide colours of BT.2020.
python3 - "$to" <<'P'
import math, sys
n = 33
def light(v): return v / 12.92 if v <= 0.04045 else ((v + 0.055) / 1.055) ** 2.4
def hlg(e): return math.sqrt(3 * e) if e <= 1 / 12 else 0.17883277 * math.log(12 * e - 0.28466892) + 0.55991073
wide = ((0.6274, 0.3293, 0.0433), (0.0691, 0.9195, 0.0114), (0.0164, 0.0880, 0.8956))
def pq(e):
    e = e ** 0.1593017578125
    return ((0.8359375 + 18.8515625 * e) / (1 + 18.6875 * e)) ** 78.84375
def out(rgb, kind):
    lin = [max(sum(k * light(v) for k, v in zip(row, rgb)) * 0.203, 0) for row in wide]
    if kind == "pq": return [pq(v / 10) for v in lin]
    y = 0.2627 * lin[0] + 0.678 * lin[1] + 0.0593 * lin[2]
    # From what a display of 1000 nits gives back to what the camera saw.
    return [hlg(v * max(y, 1e-9) ** (1 / 1.2 - 1)) for v in lin]
for kind in "hlg", "pq":
    with open(f"{sys.argv[1]}/{kind}.cube", "w") as f:
        f.write(f"LUT_3D_SIZE {n}\n")
        for b in range(n):
            for g in range(n):
                for r in range(n): f.write("%f %f %f\n" % tuple(out((r / (n - 1), g / (n - 1), b / (n - 1)), kind)))
P
make -t 6 -i build/clock.mov -f lavfi -t 6 -i "aevalsrc='if(lt(mod(t,1),0.1),0.5*sin(2*PI*1000*t),0)':s=48000" -vf "scale=1728:1116,setparams=color_trc=bt709" \
    -c:v libx264 -preset ultrafast -qp 4 -g 30 -c:a pcm_s16le "$to/base.mov"
base="$to/base.mov"
x264="-c:v libx264 -preset veryfast -crf 14 -pix_fmt yuv420p"
aac="-c:a aac -b:a 160k"
# Three at a time: this Mac may have other things to do.
{
    make -i "$base" $x264 -g 250 -bf 3 $aac -ar 44100 -ac 2 "$to/plain.mp4"
    make -i "$to/plain.mp4" -c copy -movflags faststart "$to/fast.mp4"
    head -c $(($(stat -f %z "$to/plain.mp4") * 6 / 10)) "$to/plain.mp4" > "$to/broken.mp4"
    head -c $(($(stat -f %z "$to/fast.mp4") * 6 / 10)) "$to/fast.mp4" > "$to/short.mp4"
    rm "$to/fast.mp4"
    # Laid down, with a note that says how to turn it, as a phone does it.
    make -i "$base" -vf transpose=1 $x264 -g 60 $aac "$to/lying.mp4"
    make -display_rotation 90 -i "$to/lying.mp4" -c copy "$to/turned.mov"
    rm "$to/lying.mp4"
    make -i "$to/plain.mp4" -vn -c:a copy "$to/sound.mp4"
    # Nothing was heard for 1.5 s, as in a call that was recorded.
    make -i "$to/plain.mp4" -c copy -bsf:a "noise=drop='between(pts*tb,2.3,3.8)'" "$to/hole.mp4"
    # Nothing was seen at first. Once as it can be copied, once as it has to be drawn anew.
    make -itsoffset 1.2 -i "$to/plain.mp4" -i "$to/plain.mp4" -map 0:v -map 1:a -c copy "$to/late.mp4"
    make -itsoffset 1.2 -i "$to/turned.mov" -i "$to/plain.mp4" -map 0:v -map 1:a -c copy "$to/late.mov"
} &
{
    # As a phone films, and as films in HDR10 are.
    for kind in "hdr hlg arib-std-b67" "hdr10 pq smpte2084"; do
        set -- $kind
        make -i "$base" -vf "lut3d=$to/$2.cube,scale=out_color_matrix=bt2020nc:out_range=tv,format=yuv420p10le,setparams=color_primaries=bt2020:color_trc=$3:colorspace=bt2020nc" -c:v hevc_videotoolbox -profile:v main10 -b:v 20M -tag:v hvc1 \
            -color_primaries bt2020 -color_trc $3 -colorspace bt2020nc $aac "$to/$1.mov"
    done
    make -i "$base" -vf fps=24:round=up -c:v prores_ks -profile:v 2 -vendor apl0 -c:a pcm_s16le "$to/prores.mov"
    make -i "$base" -vf format=yuv444p10le,crop=1727:1115:0:0,fps=30:round=up -c:v prores_ks -profile:v 4 -vendor apl0 -an "$to/odd.mov"
} &
{
    make -i "$base" -vf "select='not(mod(n,7))+lt(mod(n,60),9)'" -fps_mode vfr $x264 $aac "$to/uneven.mp4"
    make -i "$base" -an $x264 "$to/silent.mp4"
    make -i "$base" -an $x264 -g 9999 -keyint_min 9999 -sc_threshold 0 -preset ultrafast -vf "scale=3456:2232" "$to/onekey.mp4"
    # Squeezed to half its width, and the sound begins late and has six channels.
    make -i "$base" -itsoffset 0.5 -i "$base" -map 0:v -map 1:a -vf scale=864:1116,setsar=2 $x264 -c:a aac -ac 6 "$to/squeezed.mp4"
} &
wait
for f in plain broken short turned sound hdr hdr10 prores odd uneven silent onekey squeezed hole late; do ls "$to"/$f.* >/dev/null; done

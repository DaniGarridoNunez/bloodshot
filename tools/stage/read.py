"""Reads the stage clock out of a video, one line per frame: <frame time> <stage time>.

    read.py VIDEO X Y W H

The rectangle is where the stage sits in the picture, as shares of it. Frames in which the strip is
cut off or blurred print `-`, so a check can tell a missing clock from a wrong one. So do those that are
white all along it: that is something light in front of the clock, which would take 17 minutes to say so.
"""
import json, subprocess, sys

BITS = 20
video, x, y, w, h = sys.argv[1], *map(float, sys.argv[2:6])
info = json.loads(subprocess.check_output(["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries",
    "stream=width,height:frame=pts_time", "-of", "json", video]))
W, H = info["streams"][0]["width"], info["streams"][0]["height"]
times = [float(f["pts_time"]) for f in info["frames"]]
row = int((y + h * (1 - 12 / 600)) * H)
line = subprocess.run(["ffmpeg", "-v", "fatal", "-i", video, "-vf", f"crop={W}:2:0:{row & ~1},format=gray", "-fps_mode",
    "passthrough", "-f", "rawvideo", "-"], stdout=subprocess.PIPE, check=True).stdout
for i, t in enumerate(times):
    pixels = line[i * W * 2:i * W * 2 + W]
    bits = [pixels[int((x + w * (b + 0.5) / BITS) * W)] for b in range(BITS)]
    sure = all(v < 60 or v > 195 for v in bits) and any(v < 60 for v in bits)
    print(f"{t:.4f}", f"{sum((v > 127) << (BITS - 1 - b) for b, v in enumerate(bits)) / 1000:.3f}" if sure else "-")

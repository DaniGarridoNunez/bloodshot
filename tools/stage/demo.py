"""Writes a pointer script for VIAL_POINTER that looks like somebody at work in the stage's app.

    python3 tools/stage/demo.py > build/demo.txt
    build/stage build/demo.mov 18 build/demo.txt

Presses at 2.4, 3.6, 7.6 and 15.2 seconds, typing from 8.6 to 10.6, and nothing at all from 10.7 to 14.
"""
import math

X, Y = 264, 158.5  # the app's top left on a 1728 by 1117 display


def glide(out, t0, t1, a, b, bend):
    """A hand's way from `a` to `b`: slow, fast, slow, and never quite straight."""
    n = max(2, round((t1 - t0) * 60))
    dx, dy = b[0] - a[0], b[1] - a[1]
    for i in range(n + 1):
        k = i / n
        s = k * k * k * (k * (6 * k - 15) + 10)
        off = bend * math.sin(math.pi * s)
        out.append((t0 + (t1 - t0) * k, a[0] + dx * s - dy * off, a[1] + dy * s + dx * off, "move"))


def press(out, t, at):
    out.append((t, *at, "down"))
    out.append((t + 0.09, *at, "up"))


start = (X + 700, Y + 620)
rows = [(X + 294, Y + 156 + 56 * i) for i in range(5)]
share = (X + 1118, Y + 66)
out = [(0, *start, "move")]
glide(out, 1.2, 2.2, start, rows[0], 0.08)
press(out, 2.4, rows[0])
glide(out, 2.9, 3.4, rows[0], rows[1], -0.1)
press(out, 3.6, rows[1])
glide(out, 6.2, 7.3, rows[1], share, -0.07)
press(out, 7.6, share)
glide(out, 8.0, 8.5, share, (share[0] - 160, share[1] + 210), 0.1)
rest = (share[0] - 160, share[1] + 210)
t, i = 8.6, 0
while t < 10.6:
    out.append((t, *rest, "key"))
    t += 0.09 + 0.05 * ((i * 7) % 5) / 4
    i += 1
glide(out, 14.0, 15.0, rest, rows[4], 0.06)
press(out, 15.2, rows[4])
glide(out, 16.0, 17.2, rows[4], start, 0.1)
for t, x, y, what in sorted(out, key=lambda r: r[0]):
    print(f"{t:.4f} {x:.2f} {y:.2f} {what}")

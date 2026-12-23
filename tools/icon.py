"""Draws the layers of the app's icon, a bloodshot eye whose iris is the record button, into mac/Bloodshot.icon.

    python3 tools/icon.py

Icon Composer's own files decide what is glass, and macOS adds the light to it. Look at the result with
Xcode's `ictool mac/Bloodshot.icon --export-image ...`, small sizes first.
"""
import math, os, random

SIDE, MID, IRIS, PUPIL, SEED = 1024, 512, 300, 118, 2
OUT = os.path.join(os.path.dirname(__file__), "..", "mac", "Bloodshot.icon", "Assets")


def polar(r, a, x=MID, y=MID): return x + r * math.cos(a), y + r * math.sin(a)


def d(points): return "M" + "L".join(f"{x:.1f} {y:.1f}" for x, y in points) + "Z"


def save(name, body, defs=""):
    with open(os.path.join(OUT, name + ".svg"), "w") as f:
        f.write(f'<svg xmlns="http://www.w3.org/2000/svg" width="{SIDE}" height="{SIDE}" viewBox="0 0 {SIDE} {SIDE}">'
                f'{"<defs>" + defs + "</defs>" if defs else ""}{body}</svg>\n')


def radial(name, stops, r, x=MID, y=MID):
    inner = "".join(f'<stop offset="{at}" stop-color="{c}" stop-opacity="{o}"/>' for at, c, o in stops)
    return f'<radialGradient id="{name}" gradientUnits="userSpaceOnUse" cx="{x}" cy="{y}" r="{r}">{inner}</radialGradient>'


def walk(rng, x, y, a, length, away):
    """The way of one vessel in steps of 4: to the iris, or `away` to one side of the one it left."""
    spine, turn = [(x, y, a)], 0.0
    for i in range(int(length / 4)):
        turn = turn * 0.9 + rng.gauss(0, 0.017)
        home = math.atan2(MID - y, MID - x)
        a += turn + (0.004 * away if away else 0.022 * math.atan2(math.sin(home - a), math.cos(home - a)))
        x, y = x + 4 * math.cos(a), y + 4 * math.sin(a)
        if math.hypot(x - MID, y - MID) < IRIS + 30: break
        spine.append((x, y, a))
    return spine


def grow(rng, tree, x, y, a, width, length, depth=0, away=0):
    """Adds a vessel that keeps clear of all others, and the ones that leave it."""
    for _ in range(60):
        spine = walk(rng, x, y, a + rng.uniform(-0.12, 0.12), length, away)
        clear = all(math.hypot(px - qx, py - qy) > 24 for other, _ in tree for qx, qy, _ in other[::3] if math.hypot(qx - x, qy - y) > 40 for px, py, _ in spine[4::3])
        if clear and len(spine) * 4 > length * 0.55: break
    else: return
    tree.append((spine, width))
    side = away or rng.choice([-1, 1])
    for at in ([0.26, 0.47, 0.68] if depth == 0 else [0.45] if length > 95 else []):
        side = -side
        i = int(len(spine) * (at + rng.uniform(-0.05, 0.05)))
        fx, fy, fa = spine[i]
        grow(rng, tree, fx, fy, fa + side * rng.uniform(0.5, 0.72), width * (1 - at) * 0.72, length * (1 - at) * 0.8, depth + 1, side)


def veins():
    tree = []
    rng = random.Random(SEED)
    # From the corners of the eye, where they are, and never two of the same weight next to each other.
    for degrees, width, length in [(14, 12, 280), (39, 17, 400), (68, 8, 240), (127, 16, 390), (157, 10, 300), (187, 14, 280), (219, 18, 410),
                                   (252, 8, 230), (306, 10, 300), (330, 17, 390), (355, 9, 260)]:
        a = math.radians(degrees)
        x, y = polar(min(540 / max(abs(math.cos(a)), abs(math.sin(a))), 610), a)
        grow(rng, tree, x, y, a + math.pi, width, length)
    def shape(spine, width):
        n = len(spine)
        half = [width / 2 * (1 - i / (n - 1)) ** 0.8 + 0.4 for i in range(n)]
        left = [(x - h * math.sin(a), y + h * math.cos(a)) for (x, y, a), h in zip(spine, half)]
        right = [(x + h * math.sin(a), y - h * math.cos(a)) for (x, y, a), h in zip(spine, half)]
        return d(left + right[::-1])
    save("veins", f'<path fill="url(#v)" d="{"".join(shape(*v) for v in tree)}"/>',
         radial("v", [(0.5, "#ff5562", 0.45), (0.66, "#f22b44", 0.9), (1, "#c80f2c", 1)], 640))


def shade():
    lid = '<linearGradient id="l" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#6a2348" stop-opacity=".26"/><stop offset=".3" stop-color="#5b1f4a" stop-opacity="0"/></linearGradient>'
    save("shade", f'<rect width="{SIDE}" height="{SIDE}" fill="url(#s)"/><rect width="{SIDE}" height="{SIDE}" fill="url(#l)"/>',
         radial("s", [(0.5, "#ffffff", 0), (0.72, "#e2c4d6", 0.28), (0.88, "#d98a9f", 0.4), (1, "#a82745", 0.6)], 730, MID, 480) + lid)


def halo():
    r = IRIS + 60
    save("halo", f'<circle cx="{MID}" cy="{MID + 12}" r="{r}" fill="url(#h)"/>',
         radial("h", [((IRIS - 14) / r, "#7d0a1e", 0.55), ((IRIS + 14) / r, "#a01228", 0.26), (1, "#c02038", 0)], r, MID, MID + 12))


def iris():
    rng = random.Random(5)
    shapes = {}
    def fibre(tone, r0, r1, a, half):
        bend, mid = rng.uniform(-0.025, 0.025), r0 + (r1 - r0) * 0.35
        shapes.setdefault(tone, []).append(d([polar(r0, a), polar(mid, a + bend / 2 + half / mid), polar(r1, a + bend), polar(mid, a + bend / 2 - half / mid)]))
    def around(n):
        for k in range(n): yield 2 * math.pi * (k + rng.uniform(-0.45, 0.45)) / n
    for a in around(150): fibre("#ffc0a0", IRIS * rng.uniform(0.43, 0.48), IRIS * rng.uniform(0.6, 0.86), a, rng.uniform(1.0, 2.6))
    for a in around(130): fibre("#ff7d63", IRIS * rng.uniform(0.46, 0.6), IRIS * rng.uniform(0.75, 0.96), a, rng.uniform(1.2, 3.0))
    for a in around(150): fibre("#7a0018", IRIS * rng.uniform(0.62, 0.86), IRIS * 0.99, a, rng.uniform(1.4, 3.6))
    body = "".join(f'<path fill="{tone}" fill-opacity="{o}" d="{"".join(shapes[tone])}"/>' for tone, o in [("#7a0018", 0.34), ("#ff7d63", 0.42), ("#ffc0a0", 0.5)])
    # Light that comes in from above leaves below, as in a marble.
    save("iris", f'<circle cx="{MID}" cy="{MID}" r="{IRIS}" fill="url(#i)"/>{body}<circle cx="{MID}" cy="{MID}" r="{IRIS}" fill="url(#g)"/><circle cx="{MID}" cy="{MID}" r="{IRIS}" fill="url(#k)"/>',
         radial("i", [(0.38, "#ff5a30", 1), (0.5, "#ff2230", 1), (0.74, "#f00028", 1), (0.9, "#bf001f", 1), (1, "#780012", 1)], IRIS)
         + radial("g", [(0, "#ff9450", 0.85), (0.45, "#ff5a3c", 0.4), (1, "#ff2a36", 0)], IRIS * 0.95, MID, MID + IRIS * 0.82)
         + radial("k", [(0.55, "#3a000c", 0), (1, "#3a000c", 0.55)], IRIS * 1.55, MID, MID + IRIS * 0.62))


def pupil():
    ring = lambda r, c, o, w: f'<circle cx="{MID}" cy="{MID}" r="{r}" fill="none" stroke="{c}" stroke-opacity="{o}" stroke-width="{w}"/>'
    save("pupil", f'<circle cx="{MID}" cy="{MID}" r="{PUPIL}" fill="url(#p)"/><circle cx="{MID}" cy="{MID}" r="{PUPIL}" fill="url(#c)"/>'
         + ring(PUPIL * 0.78, "#ff8a94", 0.16, 3) + ring(PUPIL * 0.5, "#c58cff", 0.2, 3),
         radial("p", [(0, "#2a0716", 1), (0.5, "#12030b", 1), (1, "#040002", 1)], PUPIL)
         + radial("c", [(0, "#8a5cff", 0.55), (0.5, "#c23a7a", 0.2), (1, "#c23a7a", 0)], PUPIL * 0.9, MID + 34, MID + 52))


def light():
    # The window that the eye looks at, bent as the eye is, and what comes back from the other side.
    a0, a1, r0, r1, soft = math.radians(204), math.radians(250), IRIS * 0.44, IRIS * 0.83, 26
    at = lambda r, a: "{:.1f} {:.1f}".format(*polar(r, a))
    pane = (f"M{at(r1, a0 + soft / r1)}A{r1} {r1} 0 0 1 {at(r1, a1 - soft / r1)}Q{at(r1, a1)} {at(r1 - soft, a1)}L{at(r0 + soft, a1)}Q{at(r0, a1)} {at(r0, a1 - soft / r0)}"
            f"A{r0} {r0} 0 0 0 {at(r0, a0 + soft / r0)}Q{at(r0, a0)} {at(r0 + soft, a0)}L{at(r1 - soft, a0)}Q{at(r1, a0)} {at(r1, a0 + soft / r1)}Z")
    back = "L".join(at(IRIS * 0.87, math.radians(26 + i)) for i in range(41))
    save("light", f'<path fill="url(#w)" d="{pane}"/><path fill="none" stroke="#fff" stroke-opacity=".55" stroke-width="10" stroke-linecap="round" d="M{back}"/>',
         f'<linearGradient id="w" gradientUnits="userSpaceOnUse" x1="{MID - 215}" y1="{MID - 215}" x2="{MID - 75}" y2="{MID - 75}"><stop offset="0" stop-color="#fff" stop-opacity="1"/><stop offset="1" stop-color="#fff" stop-opacity=".72"/></linearGradient>')


os.makedirs(OUT, exist_ok=True)
for part in (shade, veins, halo, iris, pupil, light): part()

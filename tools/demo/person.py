"""Films the person in the pictures of the README: Rain, a character by the Blender Studio, at a kitchen table,
who says the words of words.json.

    blender -b --disable-autoexec rain.blend -P tools/demo/person.py -- OUT_FOLDER FIRST LAST [WIDTH SAMPLES]

rain.blend is Rain v4 from https://studio.blender.org/characters/rain/v4/, CC BY 4.0, (c) Blender Foundation.
Writes a PNG a frame, 30 a second, FIRST 0 and LAST 587 for all of them. Several can run side by side on parts of
the film. Then

    ffmpeg -framerate 30 -i OUT_FOLDER/%04d.png -vf scale=out_color_matrix=bt709:out_range=tv,format=yuv420p \\
        -c:v libx264 -preset slow -crf 17 -colorspace bt709 -color_primaries bt709 -color_trc bt709 tools/demo/person.mp4
"""
import json, math, os, random, re, sys

import bpy
from mathutils import Matrix, Vector

FPS, SECONDS = 30, 18
QUIET = 1.6  # before the first word's second 0: Bloodshot opens the camera, and then the recording begins
args = sys.argv[sys.argv.index("--") + 1:]
out, first, last = args[0], int(args[1]), int(args[2])
width, samples = (int(args[3]), int(args[4])) if len(args) > 3 else (1280, 24)
words = json.load(open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "words.json")))["words"]
scene = bpy.context.scene
rig = bpy.data.objects["RIG-rain"]
bone = rig.pose.bones
CM = 0.01


def material(name, colour, rough=0.6, glow=0.0, metal=0.0):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    b = m.node_tree.nodes["Principled BSDF"]
    b.inputs["Base Color"].default_value = (*colour, 1)
    b.inputs["Roughness"].default_value = rough
    b.inputs["Metallic"].default_value = metal
    if glow:
        b.inputs["Emission Color"].default_value = (*colour, 1)
        b.inputs["Emission Strength"].default_value = glow
    return m


def solid(kind, at, size, m, turn=(0, 0, 0), bevel=0.0, **more):
    getattr(bpy.ops.mesh, f"primitive_{kind}_add")(location=at, rotation=[math.radians(a) for a in turn], **more)
    o = bpy.context.object
    o.scale = size
    o.data.materials.append(m)
    if bevel:
        o.modifiers.new("b", "BEVEL").width = bevel
        o.modifiers["b"].segments = 3
    if kind != "cube":
        bpy.ops.object.shade_smooth()
    return o


def light(at, to, watts, size, colour):
    l = bpy.data.lights.new("l", "AREA")
    l.energy, l.size, l.color = watts, size, colour
    o = bpy.data.objects.new("l", l)
    scene.collection.objects.link(o)
    o.location = at
    o.rotation_euler = (Vector(to) - Vector(at)).to_track_quat("-Z", "Y").to_euler()


def kitchen():
    wall, wood = material("wall", (0.36, 0.45, 0.38), 0.9), material("wood", (0.42, 0.23, 0.11), 0.55)
    tile, white = material("tile", (0.86, 0.82, 0.74), 0.25), material("white", (0.9, 0.88, 0.84), 0.4)
    solid("cube", (0, 2.6, 1.5), (3.2, 0.05, 1.6), wall)
    for i in range(-13, 14):  # a row of tiles under the shelf
        for j in range(3):
            solid("cube", (i * 0.16 + (j % 2) * 0.08, 2.53, 0.98 + j * 0.105), (0.076, 0.012, 0.049), tile, bevel=0.004)
    solid("cube", (0, 2.3, 0.86), (3.2, 0.34, 0.035), wood, bevel=0.01)
    solid("cube", (0, 2.32, 0.4), (3.2, 0.3, 0.42), white, bevel=0.01)
    # The window at the left, with the morning in it.
    solid("cube", (-1.12, 2.52, 1.76), (0.50, 0.02, 0.46), material("sky", (0.72, 0.87, 1.0), 1, 5.5))
    solid("uv_sphere", (-1.35, 2.50, 1.38), (0.30, 0.01, 0.16), material("tree", (0.30, 0.55, 0.25), 1, 1.4))
    solid("uv_sphere", (-0.86, 2.50, 1.34), (0.26, 0.01, 0.12), material("tree2", (0.42, 0.64, 0.30), 1, 1.5))
    for x in (-1.63, -1.12, -0.61):
        solid("cube", (x, 2.48, 1.76), (0.028, 0.03, 0.49), white)
    for z in (1.28, 1.76, 2.24):
        solid("cube", (-1.12, 2.48, z), (0.53, 0.03, 0.026), white)
    # Two shelves at the right with what a kitchen has on them.
    random.seed(4)
    pots = [material(f"p{i}", c, 0.35) for i, c in enumerate([(0.80, 0.30, 0.12), (0.93, 0.70, 0.25), (0.16, 0.35, 0.38), (0.9, 0.86, 0.78), (0.55, 0.20, 0.16)])]
    for z in (1.50, 1.95):
        solid("cube", (0.98, 2.42, z), (0.72, 0.14, 0.018), wood, bevel=0.006)
        x = 0.36
        while x < 1.62:
            r, h = random.uniform(0.045, 0.075), random.uniform(0.07, 0.14)
            solid("cylinder", (x + r, 2.40, z + 0.018 + h), (r, r, h), random.choice(pots), bevel=0.012)
            x += 2 * r + random.uniform(0.02, 0.07)
    # A plant on the counter, and a lamp that hangs above it.
    leaf = material("leaf", (0.13, 0.36, 0.13), 0.45)
    solid("cylinder", (0.52, 2.12, 1.00), (0.11, 0.11, 0.11), pots[0], bevel=0.02)
    for i in range(26):
        a, up = i * 2.4, 0.25 + 0.75 * random.random()
        solid("uv_sphere", (0.52 + 0.20 * math.cos(a) * up, 2.12 + 0.14 * math.sin(a) * up, 1.16 + 0.25 * up), (0.085, 0.032, 0.018), leaf, (math.degrees(0.3), -38 * math.cos(a), math.degrees(a)))
    solid("cone", (-0.36, 2.0, 2.02), (0.17, 0.17, 0.12), material("shade", (0.80, 0.33, 0.14), 0.4))
    solid("uv_sphere", (-0.36, 2.0, 1.90), (0.075, 0.075, 0.075), material("bulb", (1.0, 0.72, 0.38), 1, 22))
    for x in (0.62, 0.98, 1.34):  # small lights under the shelf
        solid("uv_sphere", (x, 2.36, 1.455), (0.016, 0.016, 0.012), material("spot", (1.0, 0.78, 0.48), 1, 40))


def cloth(name, colour):
    for slot in bpy.data.objects[name].material_slots:
        for n in slot.material.node_tree.nodes:
            if n.type == "BSDF_PRINCIPLED":
                s = n.inputs["Base Color"]
                for l in list(s.links):
                    slot.material.node_tree.links.remove(l)
                s.default_value = (*colour, 1)


def stage():
    kitchen()
    head = rig.matrix_world @ bone["DEF-Head"].head
    light((-1.3, -0.9, head.z + 0.55), head, 40, 0.9, (1.0, 0.95, 0.88))  # the window beside the table
    light((1.2, -1.2, head.z - 0.05), head, 9, 1.2, (1.0, 0.80, 0.62))
    light((0.0, -0.9, head.z - 0.45), head, 3.5, 0.6, (0.85, 0.92, 1.0))  # the display of the Mac
    light((0.85, 1.0, head.z + 0.75), head + Vector((0, 0, 0.12)), 26, 0.5, (1.0, 0.78, 0.55))
    light((-0.9, 1.1, head.z + 0.6), head + Vector((0, 0, 0.1)), 14, 0.5, (0.80, 0.90, 1.0))
    light((0, 1.2, 2.5), (0, 2.5, 1.2), 16, 1.6, (1.0, 0.88, 0.72))
    world = bpy.data.worlds.new("w")
    scene.world = world
    world.use_nodes = True
    world.node_tree.nodes["Background"].inputs[0].default_value = (0.55, 0.47, 0.40, 1)
    world.node_tree.nodes["Background"].inputs[1].default_value = 0.22
    camera = bpy.data.objects.new("c", bpy.data.cameras.new("c"))
    scene.collection.objects.link(camera)
    scene.camera = camera
    camera.location = (0.0, -1.32, head.z + 0.105)
    camera.rotation_euler = (math.radians(88.6), 0, 0)
    c = camera.data
    c.lens = 48
    c.dof.use_dof, c.dof.focus_distance, c.dof.aperture_fstop = True, 1.22, 1.1
    for side, x in (("L", 1), ("R", -1)):
        # The arms hang down, the hands lie on the table below the picture.
        b = bone[f"IK-Hand.{side}"]
        b.matrix = Matrix.Translation(Vector((0.30 * x, -0.20, 0.93)) - b.matrix.translation) @ b.matrix
        bpy.context.view_layer.update()


def bump(t, at, wide):
    return math.exp(-(((t - at) / wide) ** 2))


VOWEL = {"a": (1.0, 0.1), "e": (0.62, 0.7), "i": (0.5, 0.9), "o": (0.8, -0.8), "u": (0.42, -1.0), "y": (0.42, 0.7)}
beats = []  # when the mouth opens, how far, and how wide: -1 for an o, 1 for an ee
for w in words:
    v = [m.group()[0].lower() for m in re.finditer(r"[aeiouy]+", re.sub(r"(?<=[a-z]{2})e(?=[^a-z]*$)", "", w["text"].lower()))] or ["a"]
    for i, k in enumerate(v):
        beats.append((w["a"] + (w["b"] - w["a"]) * (i + 0.5) / len(v), *VOWEL[k], (w["b"] - w["a"]) / len(v) * 0.48))
blinks = [0.85, 2.72, 4.75, 7.55, 9.05, 11.75, 12.9, 14.3, 16.7]
# Where the eyes go: into the camera, or to what the hand does on the display.
looks = [(0.0, 0, 0), (2.0, -9, -13), (4.0, -7, -14), (4.9, 0, 0), (6.6, 12, -9), (7.9, 0, 0), (8.6, -11, -15), (11.55, 0, 0), (13.8, -8, -15), (15.6, 0, 0), (18.0, 0, 0)]


def look(t):
    t = max(t, 0)
    for (a, *p), (b, *q) in zip(looks, looks[1:]):
        if a <= t <= b:
            k = min(1, (t - a) / 0.16) if a else 1
            before = looks[max(0, [l[0] for l in looks].index(a) - 1)][1:]
            k = k * k * (3 - 2 * k)
            return [m + (n - m) * k for m, n in zip(before, p)]
    return [0, 0]


def slow(t, seed):
    """Drifts between -1 and 1 and is back where it was after the whole film."""
    r = random.Random(seed)
    return sum(math.sin(2 * math.pi * n * t / SECONDS + r.uniform(0, 6.3)) / n ** 0.5 for n in (2, 3, 5, 8)) / 2.1


def pose(t):
    open_, wide = 0.0, 0.0
    for at, o, w, s in beats:
        k = bump(t, at, max(0.05, s))
        open_, wide = max(open_, o * k), wide + w * k
    wide = max(-1, min(1, wide))
    talks = min(1, sum(bump(t, at, 0.22) for at, *_ in beats))
    x, z = look(t)

    def turn(name, a=0, b=0, c=0):
        bone[name].rotation_mode = "XYZ"
        bone[name].rotation_euler = [math.radians(v) for v in (a, b, c)]

    turn("MSTR-Jaw", 0.6 + 9.5 * open_)
    bone["MSTR-Mouth"].scale = (1 + 0.10 * wide - (0.05 if wide < 0 else 0), 1, 1)
    smile = 1.25 - 0.35 * open_ + 0.35 * (1 - talks)
    shut = 0.03 + max((1 if abs(t - b) < 0.035 else max(0, 1 - (abs(t - b) - 0.035) / 0.075)) for b in blinks) - 0.012 * z
    for s in "LR":
        bone[f"ACT-Lips_Corner.{s}"].location = ((0.45 + 0.35 * wide) * CM, smile * CM, 0)
        bone[f"ACT-Eyelid_Upper.{s}"].location = (0, -min(2.0, shut * 1.75) * CM, 0)
        bone[f"ACT-Eyelid_Lower.{s}"].location = (0, 0.16 * smile * CM, 0)
        bone[f"ACT-Cheek_Outer.{s}"].location = (0, 0.5 * smile * CM, 0)
        bone[f"MSTR-Eyebrow.{s}"].location = (0, (0.25 + 0.45 * slow(t, 5) * talks + 0.55 * bump(t, 0.6, 0.35) + 0.6 * bump(t, 5.6, 0.4) + 0.6 * bump(t, 16.1, 0.4)) * CM, 0)
    nod = 1.6 * sum(o * bump(t, at, 0.12) for at, o, *_ in beats)
    turn("FK-Head", 1.0 + 1.1 * slow(t, 1) + nod - 0.16 * z, 2.6 * slow(t, 2) + 0.22 * x, 2.4 * slow(t, 3) + 1.5)
    turn("FK-Neck", 0.5 * slow(t, 4), 1.2 * slow(t, 2), 0.8 * slow(t, 3))
    bone["TGT-Eyes"].location = (x * CM, z * CM, 0)
    bone["MSTR-Chest"].location = (0.5 * slow(t, 6) * CM, 0.22 * math.sin(2 * math.pi * t / 3.6) * CM, 0)


stage()
r = scene.render
r.resolution_x, r.resolution_y, r.resolution_percentage, r.fps = width, width * 9 // 16, 100, FPS
r.image_settings.file_format = "PNG"
r.use_motion_blur = False
scene.view_settings.view_transform = "AgX"
scene.view_settings.look = "AgX - Medium High Contrast"
scene.view_settings.exposure = 0.25
scene.eevee.taa_render_samples = samples
os.makedirs(out, exist_ok=True)
for f in range(first, last + 1):
    path = f"{out}/{f:04}.png"
    if os.path.exists(path):
        continue
    pose(f / FPS - QUIET)
    bpy.context.view_layer.update()
    r.filepath = path
    bpy.ops.render.render(write_still=True)

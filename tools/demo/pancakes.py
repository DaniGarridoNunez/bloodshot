"""Takes the photo on the recipe page.

    blender -b -P tools/demo/pancakes.py -- OUT.png [SAMPLES]
"""
import math, random, sys

import bmesh, bpy
from mathutils import Vector, noise

args = sys.argv[sys.argv.index("--") + 1:]
bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene
random.seed(11)


def link(o):
    scene.collection.objects.link(o)
    return o


def material(name, colour, rough=0.5, through=0.0, under=0.0, coat=0.0):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    b = m.node_tree.nodes["Principled BSDF"].inputs
    b["Base Color"].default_value = (*colour, 1)
    b["Roughness"].default_value = rough
    b["Transmission Weight"].default_value = through
    b["IOR"].default_value = 1.45
    b["Coat Weight"].default_value = coat
    if under:
        b["Subsurface Weight"].default_value = under
        b["Subsurface Radius"].default_value = (0.9, 0.45, 0.2)
        b["Subsurface Scale"].default_value = 0.08
    return m


def lathe(name, profile, m, around=128, shape=None):
    """Turns a line of (radius, height) points around the middle."""
    b = bmesh.new()
    rings = []
    for r, z in profile:
        ring = []
        for i in range(around):
            a = 2 * math.pi * i / around
            p = Vector((r * math.cos(a), r * math.sin(a), z))
            ring.append(b.verts.new(shape(p) if shape else p))
        rings.append(ring)
    for p, q in zip(rings, rings[1:]):
        for i in range(around):
            b.faces.new((p[i], p[(i + 1) % around], q[(i + 1) % around], q[i]))
    for ring, turn in ((rings[0], -1), (rings[-1], 1)):
        b.faces.new(ring[::turn])
    d = bpy.data.meshes.new(name)
    b.to_mesh(d)
    d.shade_smooth()
    d.materials.append(m)
    return link(bpy.data.objects.new(name, d))


def baked():
    """Brown on the faces, with a pale ring and a pale side."""
    m = material("cake", (1, 1, 1), 0.62, under=0.25)
    t = m.node_tree
    n, l = t.nodes, t.links
    at, sep = n.new("ShaderNodeTexCoord"), n.new("ShaderNodeSeparateXYZ")
    l.new(at.outputs["Object"], sep.inputs[0])
    flat = n.new("ShaderNodeCombineXYZ")
    l.new(sep.outputs[0], flat.inputs[0]); l.new(sep.outputs[1], flat.inputs[1])
    far = n.new("ShaderNodeVectorMath"); far.operation = "LENGTH"; l.new(flat.outputs[0], far.inputs[0])
    spots = n.new("ShaderNodeTexNoise"); spots.inputs["Scale"].default_value = 5.5; spots.inputs["Detail"].default_value = 7
    l.new(at.outputs["Object"], spots.inputs["Vector"])
    add = n.new("ShaderNodeMath"); add.operation = "MULTIPLY_ADD"; add.inputs[1].default_value = 0.34
    l.new(spots.outputs[0], add.inputs[0]); l.new(far.outputs["Value"], add.inputs[2])
    ramp = n.new("ShaderNodeValToRGB"); e = ramp.color_ramp.elements
    e[0].position, e[0].color = 0.40, (0.20, 0.060, 0.012, 1)
    e[1].position, e[1].color = 1.10, (0.62, 0.32, 0.095, 1)
    for p, c in ((0.80, (0.30, 0.095, 0.018, 1)), (0.98, (0.44, 0.17, 0.036, 1))):
        k = e.new(p); k.color = c
    l.new(add.outputs[0], ramp.inputs[0])
    up = n.new("ShaderNodeNewGeometry"); z = n.new("ShaderNodeSeparateXYZ"); l.new(up.outputs["Normal"], z.inputs[0])
    lift = n.new("ShaderNodeMath"); lift.operation = "ABSOLUTE"; l.new(z.outputs[2], lift.inputs[0])
    side = n.new("ShaderNodeValToRGB"); side.color_ramp.elements[0].position, side.color_ramp.elements[1].position = 0.30, 0.62
    l.new(lift.outputs[0], side.inputs[0])
    mix = n.new("ShaderNodeMix"); mix.data_type = "RGBA"
    l.new(side.outputs[0], mix.inputs["Factor"]); mix.inputs["A"].default_value = (0.80, 0.52, 0.22, 1); l.new(ramp.outputs[0], mix.inputs["B"])
    l.new(mix.outputs["Result"], n["Principled BSDF"].inputs["Base Color"])
    bump, fine = n.new("ShaderNodeBump"), n.new("ShaderNodeTexNoise")
    fine.inputs["Scale"].default_value, fine.inputs["Detail"].default_value = 26, 5
    bump.inputs["Strength"].default_value, bump.inputs["Distance"].default_value = 0.22, 0.02
    l.new(at.outputs["Object"], fine.inputs["Vector"]); l.new(fine.outputs[0], bump.inputs["Height"]); l.new(bump.outputs[0], n["Principled BSDF"].inputs["Normal"])
    return m


def wooden():
    m = material("table", (0.5, 0.3, 0.16), 0.5)
    t = m.node_tree
    at, map_, grain, ramp = (t.nodes.new(k) for k in ("ShaderNodeTexCoord", "ShaderNodeMapping", "ShaderNodeTexNoise", "ShaderNodeValToRGB"))
    map_.inputs["Scale"].default_value = (0.55, 7, 1)
    grain.inputs["Scale"].default_value, grain.inputs["Detail"].default_value, grain.inputs["Distortion"].default_value = 1.6, 8, 0.6
    ramp.color_ramp.elements[0].color, ramp.color_ramp.elements[1].color = (0.30, 0.16, 0.075, 1), (0.60, 0.39, 0.22, 1)
    ramp.color_ramp.elements[0].position, ramp.color_ramp.elements[1].position = 0.3, 0.7
    t.links.new(at.outputs["Object"], map_.inputs[0]); t.links.new(map_.outputs[0], grain.inputs["Vector"])
    t.links.new(grain.outputs[0], ramp.inputs[0]); t.links.new(ramp.outputs[0], t.nodes["Principled BSDF"].inputs["Base Color"])
    return m


# The table, the plate and what stands behind them.
bpy.ops.mesh.primitive_plane_add(size=30)
bpy.context.object.data.materials.append(wooden())
china = material("china", (0.90, 0.89, 0.86), 0.12, coat=0.4)
lathe("plate", [(0, 0.03), (1.05, 0.03), (1.10, 0.0), (1.16, 0.0), (1.55, 0.15), (1.86, 0.215), (1.88, 0.235), (1.85, 0.245), (1.52, 0.185), (1.18, 0.085), (0, 0.075)], china)
cloth = material("cloth", (0.30, 0.42, 0.45), 0.95)
bpy.ops.mesh.primitive_plane_add(size=1, location=(1.9, 1.0, 0.012), rotation=(0, 0, 0.5))
bpy.context.object.scale = (3.4, 2.6, 1)
bpy.context.object.data.materials.append(cloth)
jug = [(0, 0), (0.42, 0.0), (0.50, 0.06), (0.52, 0.5), (0.40, 0.95), (0.36, 1.15), (0.42, 1.32), (0.39, 1.32), (0.33, 1.15), (0.36, 0.95), (0, 0.9)]
lathe("jug", jug, china).location = (-1.55, 2.35, 0)
cup = [(0, 0), (0.30, 0), (0.42, 0.10), (0.50, 0.45), (0.53, 0.72), (0.50, 0.72), (0.46, 0.45), (0.44, 0.60), (0, 0.60)]
lathe("cup", cup, material("cup", (0.80, 0.34, 0.16), 0.3, coat=0.3)).location = (1.55, 2.2, 0)

# Five pancakes, no two alike.
cake, top = baked(), 0.08
for i in range(5):
    r, h = 1.12 - 0.035 * i + random.uniform(-0.03, 0.03), 0.20
    seed = Vector((i * 7.3, 2.1, 0))

    def shape(p, r=r, seed=seed):
        a = math.atan2(p.y, p.x)
        edge = 1 + 0.045 * noise.noise(Vector((math.cos(a), math.sin(a), 0)) * 1.3 + seed)
        far = p.xy.length / r
        return Vector((p.x * edge, p.y * edge, p.z + 0.05 * noise.noise(p * 1.1 + seed) * far - 0.035 * max(0, far - 0.7) / 0.3))
    side = [(r - 0.10 + 0.10 * math.cos(a), h / 2 + h / 2 * math.sin(a)) for a in [math.radians(-90 + 15 * k) for k in range(13)]]
    rows = [(r * k / 14, 0) for k in range(1, 12)] + side + [(r * k / 14, h) for k in range(11, 0, -1)]
    o = lathe("pancake", rows, cake, 160, shape)
    o.location = (random.uniform(-0.05, 0.05), random.uniform(-0.05, 0.05), top)
    o.rotation_euler = (random.uniform(-0.02, 0.02), random.uniform(-0.02, 0.02), random.uniform(0, 6))
    top += h - 0.012

# Syrup that runs over the edge.
drops = bpy.data.metaballs.new("syrup")
drops.resolution = drops.render_resolution = 0.022
drops.threshold = 0.35


def drop(x, y, z, r, flat=1.0):
    e = drops.elements.new(type="ELLIPSOID")
    e.co, e.radius = (x, y, z), r
    e.size_x, e.size_y, e.size_z = 1, 1, flat


for i in range(60):
    a, far = random.uniform(0, 6.28), 0.62 * math.sqrt(random.random())
    drop(far * math.cos(a), far * math.sin(a), top + 0.012, 0.26, 0.16)
def wall(z):
    """How far out the stack is at that height."""
    return 1.115 - 0.035 * (z - 0.08) / 0.19


for a, long in ((-1.98, 0.60), (-1.42, 0.27), (-0.92, 0.74), (-2.55, 0.36), (-0.35, 0.44), (0.7, 0.3), (2.5, 0.4)):
    for k in range(12):
        far = 0.50 + (wall(top) - 0.58) * k / 11
        drop(math.cos(a) * far, math.sin(a) * far, top + 0.006 - 0.05 * max(0, k - 8) / 3, 0.19 - 0.004 * k, 0.24)
    steps = int(long / 0.022)
    for k in range(steps):
        z, way = top - 0.045 - 0.022 * k, a + 0.030 * math.sin(k * 0.23 + a * 5)
        far = wall(z) + 0.018 - 0.06 * max(0, 1 - k / 4)
        drop(math.cos(way) * far, math.sin(way) * far, z, 0.105 - 0.030 * math.sin(math.pi * k / steps))
    drop(math.cos(way) * (far + 0.004), math.sin(way) * (far + 0.004), z - 0.02, 0.125)
for i in range(16):
    a = random.uniform(-2.7, -0.3)
    drop(1.24 * math.cos(a), 1.24 * math.sin(a), 0.115, 0.24, 0.2)
drops.materials.append(material("syrup", (0.50, 0.135, 0.012), 0.05, through=0.85))
link(bpy.data.objects.new("syrup", drops))

# Butter, blueberries, slices of banana and two leaves of mint.
bpy.ops.mesh.primitive_cube_add(size=1, location=(-0.05, -0.02, top + 0.13), rotation=(0.03, -0.04, 0.45))
butter = bpy.context.object
butter.scale = (0.42, 0.40, 0.17)
butter.data.materials.append(material("butter", (0.98, 0.76, 0.26), 0.32, under=0.5))
bpy.ops.object.transform_apply(location=False, rotation=False)
butter.modifiers.new("b", "BEVEL").width, butter.modifiers["b"].segments = 0.05, 6
bpy.ops.object.shade_smooth()
berry = material("berry", (0.045, 0.060, 0.17), 0.45, coat=0.15)
for x, y, z in [(0.40, 0.18, top + 0.12), (0.46, -0.10, top + 0.115), (0.24, 0.40, top + 0.12), (0.62, 0.10, top + 0.11), (-0.45, 0.32, top + 0.12),
                (1.38, -0.72, 0.24), (1.55, -0.48, 0.28), (1.24, -0.98, 0.25), (-1.45, -0.62, 0.27), (-1.30, -0.86, 0.25), (1.48, -0.93, 0.29), (2.25, -1.15, 0.12), (-2.15, -1.35, 0.12)]:
    s = 0.12 + random.uniform(-0.012, 0.012)
    o = lathe("berry", [(0.02, -s)] + [(s * math.cos(math.radians(a)), s * math.sin(math.radians(a)) * 0.92) for a in range(-80, 66, 8)] + [(s * 0.40, s * 0.93), (s * 0.30, s * 0.80), (s * 0.05, s * 0.76)], berry, 40)
    o.location, o.rotation_euler = (x, y, z), (random.uniform(-0.7, 0.7), random.uniform(-0.7, 0.7), 0)
fruit = material("banana", (0.95, 0.76, 0.34), 0.42, under=0.25)
for x, y, z, tx, ty in [(-1.32, -0.28, 0.24, 0.5, -0.5), (-1.45, 0.02, 0.25, 0.3, -0.35), (-1.12, -0.86, 0.22, 0.45, -0.3)]:
    o = lathe("slice", [(0.01, 0), (0.18, 0), (0.205, 0.02), (0.205, 0.07), (0.18, 0.09), (0.06, 0.088), (0.01, 0.080)], fruit, 48)
    o.location, o.rotation_euler = (x, y, z), (tx, ty, 0)
mint = material("mint", (0.10, 0.36, 0.09), 0.5)
for turn, size in ((0.5, 0.30), (2.6, 0.26), (1.5, 0.22)):
    b = bmesh.new()
    grid = [[b.verts.new((size * (k / 14), size * 0.36 * s * math.sin(math.pi * (k / 14) ** 0.8) * (1 + 0.10 * (k % 2)), 0.10 * abs(s) * size + 0.45 * size * (k / 14) - 0.5 * size * (k / 14) ** 2)) for s in (-1, -0.5, 0, 0.5, 1)] for k in range(15)]
    for p, q in zip(grid, grid[1:]):
        for i in range(4):
            b.faces.new((p[i], p[i + 1], q[i + 1], q[i]))
    d = bpy.data.meshes.new("leaf")
    b.to_mesh(d)
    d.shade_smooth()
    d.materials.append(mint)
    o = link(bpy.data.objects.new("leaf", d))
    o.location, o.rotation_euler = (0.10, 0.20, top + 0.20), (0, 0, turn)


def light(at, to, watts, size, colour):
    l = bpy.data.lights.new("l", "AREA")
    l.energy, l.size, l.color = watts, size, colour
    o = link(bpy.data.objects.new("l", l))
    o.location, o.rotation_euler = at, (Vector(to) - Vector(at)).to_track_quat("-Z", "Y").to_euler()


light((-4.2, 3.2, 4.2), (0, 0, 0.6), 620, 2.4, (1.0, 0.93, 0.82))
light((3.6, -2.6, 3.2), (0, 0, 0.5), 110, 3.0, (0.90, 0.94, 1.0))
world = bpy.data.worlds.new("w")
scene.world = world
world.use_nodes = True
world.node_tree.nodes["Background"].inputs[0].default_value = (0.95, 0.90, 0.84, 1)
world.node_tree.nodes["Background"].inputs[1].default_value = 0.42
camera = link(bpy.data.objects.new("c", bpy.data.cameras.new("c")))
camera.location = (0.55, -6.1, 3.75)
aim = Vector((0.02, 0.0, 0.60))
camera.rotation_euler = (aim - camera.location).to_track_quat("-Z", "Y").to_euler()
camera.data.lens = 62
camera.data.dof.use_dof, camera.data.dof.aperture_fstop = True, 0.55
camera.data.dof.focus_distance = (Vector((0, -0.6, 0.95)) - camera.location).length
scene.camera = camera
r = scene.render
r.engine = "CYCLES"
r.resolution_x, r.resolution_y, r.resolution_percentage = 940, 724, 100
scene.cycles.samples = int(args[1]) if len(args) > 1 else 160
scene.cycles.use_denoising = True
scene.view_settings.view_transform = "AgX"
scene.view_settings.look = "AgX - Medium High Contrast"
scene.view_settings.exposure = 0.40
r.filepath = args[0]
bpy.ops.render.render(write_still=True)

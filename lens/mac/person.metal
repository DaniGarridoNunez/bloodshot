#include <metal_stdlib>
using namespace metal;

// Somebody at home on a call, made of soft shapes. Units are the pixels of a 1920 by 1080 picture.

struct Mood {
    float breath, turn, nod, tilt, blink, open, wide, lean;
    uint clock;
};

vertex float4 whole(uint i [[vertex_id]]) { return float4(i == 1 ? 3 : -1, i == 2 ? 3 : -1, 0, 1); }

static float3 ink(uint c) { return float3(c >> 16 & 255, c >> 8 & 255, c & 255) / 255; }

// Distances to shapes, negative inside.
static float oval(float2 p, float2 r) {
    float a = length(p / r), b = length(p / (r * r));
    return b > 1e-6 ? a * (a - 1) / b : -min(r.x, r.y);
}
static float slab(float2 p, float2 reach, float r) {
    float2 q = abs(p) - reach + r;
    return length(max(q, 0)) + min(max(q.x, q.y), 0.0) - r;
}
// From `a` to `b`, `ra` wide at one end and `rb` at the other.
static float limb(float2 p, float2 a, float2 b, float ra, float rb) {
    float2 d = b - a;
    float t = saturate(dot(p - a, d) / dot(d, d));
    return length(p - a - t * d) - mix(ra, rb, t);
}
// A line that sags by `sag` in its middle, thinner towards its ends.
static float bow(float2 p, float2 reach, float thick) {
    float t = clamp(p.x / reach.x, -1.0, 1.0);
    return length(float2(p.x - t * reach.x, p.y - reach.y * (1 - t * t))) - thick * (1 - 0.55 * t * t);
}
static float melt(float a, float b, float k) {
    float h = saturate(0.5 + 0.5 * (b - a) / k);
    return mix(b, a, h) - k * h * (1 - h);
}
static float2 turned(float2 p, float a) {
    float c = cos(a), s = sin(a);
    return float2(c * p.x + s * p.y, c * p.y - s * p.x);
}
// A leaf from the origin along x.
static float leaf(float2 p, float length_, float wide) {
    float t = saturate(p.x / length_);
    float w = wide * sin(M_PI_F * pow(t, 0.8)) * (1 - 0.25 * t);
    return max(abs(p.y) - w, max(-p.x, p.x - length_)) * 0.8;
}

struct Canvas {
    float3 c;
    float px;    // Units to an output pixel.
    void lay(float3 with, float d, float alpha = 1) { c = mix(c, with, alpha * saturate(0.5 - d / px)); }
    // The same with an edge that takes `soft` units to fade.
    void mist(float3 with, float d, float soft, float alpha) { c = mix(c, with, alpha * smoothstep(soft, -soft, d)); }
};

static void room(thread Canvas &k, float2 p, constant Mood &m) {
    // The wall, lit from the window.
    float lit = exp(-length((p - float2(1420, 330)) / float2(1050, 780)));
    k.c = mix(ink(0xB99A86), ink(0xF1DFCD), saturate(0.15 + 1.25 * lit));

    // A print.
    float2 q = p - float2(235, 262);
    k.mist(ink(0x6B4A3C), slab(q - float2(-8, 12), float2(118, 146), 6), 16, 0.35);
    k.lay(ink(0xF6EEE4), slab(q, float2(116, 144), 4));
    k.lay(ink(0xE9D3BF), slab(q, float2(92, 120), 2));
    if (slab(q, float2(92, 120), 2) < 1) {
        k.lay(ink(0xC93A4B), oval(q - float2(18, -34), float2(44)));
        k.lay(ink(0x3E6A70), oval(q - float2(-60, 128), float2(120, 92)));
        k.lay(ink(0x28474F), oval(q - float2(72, 146), float2(110, 84)));
    }

    // The window.
    float2 w = p - float2(1500, 352);
    k.mist(ink(0x7A5A4A), slab(w - float2(-10, 14), float2(296, 296), 10), 22, 0.3);
    k.lay(ink(0xFBF6EF), slab(w, float2(292, 292), 8));
    float glass = slab(w, float2(268, 268), 3);
    if (glass < 1) {
        float up = saturate((w.y + 268) / 536);
        float3 sky = mix(ink(0x8FC4E4), ink(0xFDE6C8), smoothstep(0.0, 0.85, up));
        Canvas out = { sky, k.px };
        out.mist(ink(0xFFFFFF), melt(oval(w - float2(-130, -120), float2(82, 26)), oval(w - float2(-84, -140), float2(50, 30)), 20), 12, 0.75);
        out.mist(ink(0xFFFFFF), oval(w - float2(150, -30), float2(96, 20)), 12, 0.6);
        out.mist(ink(0x9DB7A5), oval(w - float2(120, 330), float2(330, 190)), 5, 1);
        out.mist(ink(0x7D9F8C), oval(w - float2(-190, 340), float2(260, 160)), 5, 1);
        for (int i = 0; i < 5; i++) out.mist(ink(0x5F8574), oval(w - float2(-215 + i * 112, 262 + 14 * (i % 2)), float2(56, 62 + 12 * (i % 3))), 5, 1);
        k.lay(out.c, glass);
        k.lay(ink(0xFBF6EF), slab(w - float2(0, 0), float2(9, 270), 2));
        k.lay(ink(0xFBF6EF), slab(w - float2(0, -70), float2(270, 8), 2));
        // Light falls in from above.
        k.lay(ink(0xFFFFFF), max(glass, abs(w.x + 0.55 * w.y + 60) - 26), 0.13);
        k.lay(ink(0xFFFFFF), max(glass, abs(w.x + 0.55 * w.y - 26) - 10), 0.13);
    }
    k.mist(ink(0x7A5A4A), slab(p - float2(1500, 676), float2(322, 16), 4), 14, 0.35);
    k.lay(ink(0xFFFBF5), slab(p - float2(1500, 658), float2(322, 14), 5));
    // Its curtain.
    float fall = p.x - 1800 - 10 * sin(p.y * 0.006);
    if (fall > -70) {
        float fold = 0.5 + 0.5 * sin(fall * 0.105 + 0.5 * sin(p.y * 0.004));
        k.lay(mix(ink(0xE3C3B0), ink(0xFFF3E8), fold), -(fall + 62), 0.96);
    }

    // A sideboard with a lamp, books and a clock.
    k.mist(ink(0x4A2F25), slab(p - float2(330, 712), float2(470, 14), 6), 22, 0.45);
    k.lay(ink(0x8C5A3F), slab(p - float2(330, 920), float2(462, 200), 8));
    k.lay(ink(0xA97051), slab(p - float2(330, 726), float2(472, 14), 6));
    k.lay(ink(0x74472F), abs(p.x - 330) - 2 + (p.y < 742 ? 9 : 0));
    k.lay(ink(0xE6C08A), oval(p - float2(296, 870), float2(10)));
    k.lay(ink(0xE6C08A), oval(p - float2(364, 870), float2(10)));

    const uint spines[5] = { 0xC94F4F, 0xF0D9B5, 0x3E6A70, 0xE59A5B, 0x5B4A6B };
    const float tall[5] = { 158, 132, 172, 146, 120 }, thick[5] = { 17, 14, 20, 15, 12 };
    float x = 24;
    for (int i = 0; i < 5; i++) {
        x += thick[i];
        float2 b = p - float2(x, 712 - tall[i] / 2);
        k.lay(ink(spines[i]) * (0.94 + 0.06 * step(0.0, b.x)), slab(b, float2(thick[i] - 1, tall[i] / 2), 3));
        k.lay(ink(0xFFF6E6), slab(b + float2(0, tall[i] / 2 - 26), float2(thick[i] - 7, 3), 1), 0.8);
        x += thick[i];
    }

    float2 lamp = p - float2(556, 0);
    float glow = exp(-length((p - float2(556, 470)) / float2(300, 300)) * 1.7);
    k.c += float3(0.42, 0.25, 0.09) * glow;
    k.lay(ink(0x5C4336), slab(lamp - float2(0, 704), float2(46, 8), 6));
    k.lay(ink(0x5C4336), slab(lamp - float2(0, 612), float2(6, 96), 4));
    float cone = max(abs(lamp.x) - mix(62.0, 104.0, saturate((p.y - 392) / 138)), abs(p.y - 461) - 69) - 4;
    float3 shade = mix(ink(0xFFE7B8), ink(0xFFC977), saturate((p.y - 400) / 150));
    k.lay(mix(shade, ink(0xFFF6DC), 0.7 * exp(-pow(lamp.x / 48, 2.0))), cone);

    // The clock counts pictures in binary, the first light worth the most. Tests read it.
    float2 g = p - float2(330, 634);
    k.lay(ink(0x2A2023), slab(g, float2(84, 82), 16));
    k.lay(ink(0x171114), slab(g, float2(74, 72), 9));
    int2 cell = clamp(int2(floor((g + 72) / 36)), 0, 3);
    bool on = m.clock >> (15 - (cell.y * 4 + cell.x)) & 1;
    k.lay(on ? ink(0xFFE9D6) : ink(0x3A2A2E), oval(g + 72 - (float2(cell) + 0.5) * 36, float2(12)));

    // A plant that reaches into the light.
    if (p.x < 1150 || p.y < 560) return;
    const float2 pot = float2(1452, 1000);
    const float3 leaves[11] = { float3(-2.62, 236, 44), float3(-0.50, 240, 44), float3(-2.25, 318, 52), float3(-0.92, 322, 54), float3(-1.90, 392, 58),
                                float3(-1.24, 398, 56), float3(-1.57, 330, 52), float3(-2.86, 178, 38), float3(-0.26, 184, 38), float3(-2.05, 232, 46), float3(-1.12, 236, 46) };
    for (int i = 0; i < 11; i++) {
        float3 l = leaves[i];
        float2 from = pot + float2((l.x + 1.57) * 26, -52);
        float2 r = turned(p - from, l.x + 0.012 * sin(m.breath * 1.2 + i));
        // They hang under their own weight.
        float side = l.x < -1.57 ? 1 : -1;
        r.y += side * 0.00065 * r.x * r.x;
        k.lay(ink(0x4C7A57), max(abs(r.y) - 3, max(-r.x, r.x - l.y * 0.5)));
        r.x -= l.y * 0.34;
        float d = leaf(r, l.y * 0.66, l.z);
        float3 green = mix(ink(0x2F6B52), ink(0x6FA873), 0.18 * (i % 5) + (r.y * side < 0 ? 0.16 : 0));
        k.lay(green, d);
        k.lay(ink(0xA9CF9B), max(d, abs(r.y) - 1.6), 0.5);
    }
    k.lay(ink(0xD98B62), max(abs(p.x - pot.x) - 78 + (p.y - 960) * 0.12, 946 - p.y));
    k.lay(ink(0xE79E76), slab(p - float2(pot.x, 958), float2(88, 18), 6));
}

static void person(thread Canvas &k, float2 p, constant Mood &m) {
    // The seat stays where it is, and a head that goes to the side comes down a little.
    p -= float2(m.lean, 0.2 * abs(m.lean)) * smoothstep(1240, 560, p.y);
    if (p.y < 170 || abs(p.x - 960) > 480) return;
    const float3 skin = ink(0xEFB491), tan = ink(0xCF8765), hair = ink(0x3B2622), shine = ink(0x754A39), wool = ink(0x2E6168), deep = ink(0x1D434B), lit = ink(0x4F8C90);
    float rise = 5 * m.breath;
    // The head turns about the neck, and what is nearer moves further.
    float2 h = turned(p - float2(960, 700 - rise * 0.8), m.tilt) - float2(m.turn * 16, -210 + m.nod * 9);
    float2 f = h - float2(m.turn * 20, m.nod * 9);

    // Hair behind the neck.
    k.lay(hair, melt(oval(h - float2(-m.turn * 10, -28), float2(196, 214)), oval(h - float2(-m.turn * 14, 122), float2(184, 128)), 60));

    // Shoulders in a sweater, daylight from the right and the lamp behind on the left.
    float2 b = p - float2(960, 948 - rise);
    float body = melt(limb(b, float2(-236, -34), float2(236, -34), 104, 104), oval(b - float2(0, 230), float2(372, 330)), 90);
    body = melt(body, oval(b - float2(0, -96), float2(176, 78)), 70);
    k.lay(mix(deep, wool, saturate(smoothstep(-320.0, 300.0, b.x) * 1.6)), body);
    k.mist(lit, max(body + 14, -body - 40 + 24 * saturate(b.x / 300)), 26, 0.4);
    k.mist(deep, bow(turned(b - float2(-262, 106), 1.40), float2(118, 24), 1.5), 9, 0.6);
    k.mist(deep, bow(turned(b - float2(262, 106), 1.74), float2(118, -24), 1.5), 9, 0.5);

    // The neck, in the shade of the chin.
    float2 c = p - float2(960, 822 - rise);
    float hole = oval(c, float2(122, 46));
    float neck = min(limb(p, float2(960 + m.turn * 8, 690), float2(960, 800 - rise), 74, 84), hole);
    k.lay(mix(tan, skin, 0.4), neck);
    k.mist(ink(0xA9634A), max(neck, oval(h - float2(4, 92), float2(150, 172))), 24, 0.65);
    // The collar goes round it.
    float collar = max(abs(hole - 13) - 16, -(c.y + 2 + 0.0011 * c.x * c.x));
    k.mist(ink(0x12323A), max(collar - 5, -hole), 12, 0.45);
    k.lay(mix(wool, lit, 0.35), collar);
    k.lay(deep, collar + 3, 0.16 + 0.16 * sin(atan2(c.y * 2.6, c.x) * 60));

    // Ears. The one turned away hides.
    for (int i = -1; i < 2; i += 2) {
        float2 e = h - float2(i * (157 - 12 * abs(m.turn)) - m.turn * 12, 18);
        k.lay(i < 0 ? mix(tan, skin, 0.45) : skin, oval(e, float2(27, 40)));
        k.lay(tan, oval(e - float2(i * 3, 2), float2(13, 24)), 0.6);
        k.lay(ink(0xF2C46D), oval(e - float2(i * 9, 42), float2(6.5)));
    }

    // The face: a round skull and a softer jaw.
    float face = melt(oval(h - float2(0, -26), float2(156, 160)), oval(h - float2(m.turn * 7, 72), float2(120, 112)), 70);
    k.lay(skin, face);
    k.mist(tan, max(face, -oval(h - float2(34, -8), float2(168, 194))), 46, 0.7);
    k.mist(ink(0xEA8D78), oval(f - float2(-86, 62), float2(24, 14)), 26, 0.45);
    k.mist(ink(0xEA8D78), oval(f - float2(86, 62), float2(24, 14)), 26, 0.45);

    // Eyes that narrow a little with the smile.
    for (int i = -1; i < 2; i += 2) {
        float2 e = f - float2(i * 62, 12);
        float lid = 1 - 0.92 * m.blink;
        float ball = max(oval(e, float2(29, 20 * lid)), oval(e - float2(0, -26), float2(60, 42)));
        k.mist(tan, oval(e - float2(0, -4), float2(34, 25)), 10, 0.3);
        if (m.blink < 0.85) {
            k.lay(ink(0xFFFBF7), ball);
            float2 iris = e - float2(m.turn * 5 - i * 2, -1);
            k.lay(ink(0x7A4A2C), max(ball, oval(iris, float2(17))));
            k.lay(ink(0x1E1210), max(ball, oval(iris, float2(9.5))));
            k.lay(ink(0xFFFFFF), max(ball, oval(iris - float2(6, -6), float2(4.6))));
            k.mist(ink(0x8A5A48), max(ball, e.y + 12 * lid), 5, 0.35);
        }
        k.lay(ink(0x2A1815), bow(e - float2(i * 3, 3 * m.blink), float2(32, mix(-19.5, 6.0, m.blink)), 4.4));
        k.lay(ink(0x452D27), bow(turned(e - float2(i * 5, -41 - 5 * m.open), i * 0.13), float2(35, -7), 7));
    }

    // Nose.
    k.mist(tan, limb(f, float2(-9, 20), float2(-15, 52), 3, 8), 11, 0.4);
    k.mist(tan, bow(f - float2(1, 60), float2(18, 7), 4.2), 3, 0.85);
    k.mist(ink(0xFFDFC6), oval(f - float2(5, 44), float2(8, 11)), 8, 0.65);

    // A mouth between two smiles, the lower one deeper the wider it opens.
    float2 o = f - float2(0, 98);
    float w = 46 + 7 * m.wide, across = min(1.0, o.x * o.x / (w * w)), arch = 1 - across;
    float top = 7 * arch, low = (8 + 34 * m.open) * arch;
    float slope = sqrt(1 + pow(2 * low / w, 2.0) * across);
    float inner = max(max(top - o.y, o.y - low) / slope, abs(o.x) - w);
    k.lay(ink(0xBC5950), min(inner - 4.5, bow(o, float2(w + 5, 8), 4.4)));
    k.lay(ink(0x5C1C22), inner);
    k.lay(ink(0xDB6A6E), max(inner, oval(o - float2(0, 14 + 34 * m.open), float2(w * 0.6, 17))));
    k.lay(ink(0xFFFAF4), max(inner, o.y - top - 1 - 11 * m.open));
    k.mist(tan, bow(o - float2(0, 28 + 26 * m.open), float2(20, 4), 3), 7, 0.45);

    // Hair in front, parted on one side.
    float crown = oval(h - float2(-m.turn * 4, -44), float2(184, 186));
    float bare = melt(oval(f - float2(34, 26), float2(134, 146)), oval(f - float2(-46, 58), float2(108, 128)), 26);
    float sides = max(oval(h - float2(-m.turn * 6, 20), float2(190, 240)), -oval(f - float2(0, 96), float2(146, 238)));
    float front = max(min(crown, max(sides, abs(h.y) - 168)), -bare);
    k.mist(ink(0x9A573F), max(face, front - 10), 12, 0.38);
    k.lay(hair, front);
    // Light that runs over the crown.
    for (int i = 0; i < 3; i++) {
        float2 r = (h - float2(-12 - m.turn * 6, -24 + 5 * i)) / float2(1, 1.03);
        float angle = atan2(r.x, -r.y) - 0.30 + 0.16 * i, reach = 0.62 - 0.17 * i;
        k.mist(shine, max(front + 5, abs(length(r) - 160 + 19 * i) - 6.5 * (1 - pow(angle / reach, 2.0))), 2.5, 0.75 * step(abs(angle), reach));
    }
}

static float3 scene(float2 p, float px, constant Mood &m) {
    Canvas k = { 0, px };
    room(k, p, m);
    person(k, p, m);
    return saturate(k.c);
}

// Video range 709 codes, straight into the two planes of the picture.
fragment float4 luma(float4 at [[position]], constant Mood &m [[buffer(0)]]) {
    float3 c = scene(at.xy, 1, m);
    // Half a code of grain, or the wall shows rings.
    float grain = fract(52.9829189 * fract(dot(floor(at.xy), float2(0.06711056, 0.00583715)))) - 0.5;
    return (16 + 219 * dot(c, float3(0.2126, 0.7152, 0.0722)) + grain) / 255;
}
fragment float4 chroma(float4 at [[position]], constant Mood &m [[buffer(0)]]) {
    float3 c = scene(at.xy * 2 - float2(0.5, 0), 2, m);
    float y = dot(c, float3(0.2126, 0.7152, 0.0722));
    return float4((128 + 224 * float2((c.b - y) / 1.8556, (c.r - y) / 1.5748)) / 255, 0, 0);
}

struct Outline {
    float2 step;     // Camera pixels to a pixel of the mask.
    float soft;
    float astray;    // By how many camera pixels the outline is off, another way in every picture.
};
// How much of a pixel the person covers: what is left of the difference between two backgrounds.
fragment float4 outline(float4 at [[position]], constant Mood &m [[buffer(0)]], constant Outline &o [[buffer(1)]]) {
    float2 p = at.xy * o.step;
    p += o.astray * float2(sin(p.y * 0.031 + m.clock * 2.4), cos(p.x * 0.027 + m.clock * 1.7));
    Canvas dark = { 0, o.soft }, light = { 1, o.soft };
    person(dark, p, m);
    person(light, p, m);
    return 1 - (light.c.g - dark.c.g);
}

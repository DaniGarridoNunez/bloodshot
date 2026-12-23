#include <metal_stdlib>
using namespace metal;

struct Corner {
    float4 position [[position]];
    float2 uv;
};

// One triangle that covers the target.
vertex Corner cover(uint i [[vertex_id]]) {
    float2 uv = float2((i << 1) & 2, i & 2);
    return { float4(uv * float2(2, -2) + float2(-1, 1), 0, 1), uv };
}

static float3 decode(float3 c) {
    return select(pow((c + 0.055) / 1.055, 2.4), c / 12.92, c <= 0.04045);
}

static float3 encode(float3 c) {
    c = saturate(c);
    return select(1.055 * pow(c, 1 / 2.4) - 0.055, c * 12.92, c <= 0.0031308);
}

static float3 to_oklab(float3 c) {
    float3 lms = float3(dot(c, float3(0.4122214708, 0.5363325363, 0.0514459929)),
                        dot(c, float3(0.2119034982, 0.6806995451, 0.1073969566)),
                        dot(c, float3(0.0883024619, 0.2817188376, 0.6299787005)));
    lms = pow(max(lms, 0), 1.0 / 3);
    return float3(dot(lms, float3(0.2104542553, 0.7936177850, -0.0040720468)),
                  dot(lms, float3(1.9779984951, -2.4285922050, 0.4505937099)),
                  dot(lms, float3(0.0259040371, 0.7827717662, -0.8086757660)));
}

static float3 from_oklab(float3 c) {
    float3 lms = float3(dot(c, float3(1, 0.3963377774, 0.2158037573)),
                        dot(c, float3(1, -0.1055613458, -0.0638541728)),
                        dot(c, float3(1, -0.0894841775, -1.2914855480)));
    lms = lms * lms * lms;
    return float3(dot(lms, float3(4.0767416621, -3.3077115913, 0.2309699292)),
                  dot(lms, float3(-1.2684380046, 2.6097574011, -0.3413193965)),
                  dot(lms, float3(-0.0041960863, -0.7034186147, 1.7076147010)));
}

// Interleaved gradient noise, 0..1. Its error is spread evenly over any 3 by 3 pixels.
static float noise(float2 p) {
    return fract(52.9829189 * fract(dot(floor(p), float2(0.06711056, 0.00583715))));
}

// Point k of a sequence that fills the unit square evenly at every length.
static float2 spread(uint k) {
    return fract(0.5 + float(k) * float2(0.7548776662, 0.5698402910));
}

static float cubic(float x) {
    x = abs(x);
    return x < 1 ? (1.5 * x - 2.5) * x * x + 1 : x < 2 ? ((-0.5 * x + 2.5) * x - 4) * x + 2 : 0;
}

constant bool with_covers [[function_constant(0)]];
constant bool with_bezel [[function_constant(1)]];
constant bool with_crop [[function_constant(2)]];
constant bool with_callouts [[function_constant(3)]];

// A Catmull-Rom kernel widened to `r` texels per output pixel, so nothing is skipped when a picture
// shrinks and nothing is softened when it does not. Only the texels in `part` are read, as in `Source`.
static float4 resample(texture2d<float> t, float2 at, float r, float4 part) {
    r = max(r, 1.0);
    int2 first = 0, last = int2(t.get_width(), t.get_height()) - 1;
    if (with_crop) first = int2(part.xy), last = int2(part.zw) - 1;
    int2 lo = int2(ceil(at - 0.5 - 2 * r)), hi = int2(floor(at - 0.5 + 2 * r));
    float4 sum = 0;
    float total = 0;
    for (int y = lo.y; y <= hi.y; y++) {
        float4 row = 0;
        float weight = 0;
        for (int x = lo.x; x <= hi.x; x++) {
            float w = cubic((x + 0.5 - at.x) / r);
            row += w * t.read(uint2(clamp(int2(x, y), first, last)));
            weight += w;
        }
        float w = cubic((y + 0.5 - at.y) / r);
        sum += w * row;
        total += w * weight;
    }
    return sum / total;
}

static float4 resample(texture2d<float> t, float2 at, float r) {
    return resample(t, at, r, float4(0, 0, t.get_width(), t.get_height()));
}

constexpr sampler smooth(filter::linear, mip_filter::linear, address::clamp_to_edge);

struct Film {
    texture2d<float> luma;
    texture2d<float> chroma;
};

// The same part of a plane of half the size.
static float4 halved(float4 part) { return ceil(part / 2); }

// The picture at texel `at`, `r` texels to an output pixel, in linear light.
static float3 sharp_at(Film f, constant Source &s, float2 at, float r) {
    float4 v;
    if (s.planar) {
        float2 half_at = (at - s.chroma) / 2 + 0.5;
        v = float4(resample(f.luma, at, r, s.part).r, resample(f.chroma, half_at, r / 2, halved(s.part)).rg, 1);
    } else {
        v = float4(resample(f.luma, at, r, s.part).rgb, 1);
    }
    return max(s.to_srgb * decode(saturate((s.to_rgb * v).rgb)), 0);
}

// The same with one tap for each plane, for pictures that are being averaged along a path.
static float3 quick_at(Film f, constant Source &s, float2 at) {
    float4 v;
    float2 half_at = (at - s.chroma) / 2 + 0.5;
    // The sampler itself holds on to the edges of a whole picture.
    if (with_crop) {
        float4 part = halved(s.part);
        half_at = clamp(half_at, part.xy + 0.5, part.zw - 0.5);
        at = clamp(at, s.part.xy + 0.5, s.part.zw - 0.5);
    }
    if (s.planar) {
        v = float4(f.luma.sample(smooth, at / s.size).r, f.chroma.sample(smooth, half_at / s.size * 2).rg, 1);
    } else {
        v = float4(f.luma.sample(smooth, at / s.size).rgb, 1);
    }
    return max(s.to_srgb * decode(saturate((s.to_rgb * v).rgb)), 0);
}

// The camera, which may have been cut out of its room.
static float4 cam_at(Film f, constant Source &s, float2 at, float r, bool sharp) {
    if (s.planar == 2) return max(sharp ? resample(f.luma, at, r) : f.luma.sample(smooth, at / s.size), 0);
    return float4(sharp ? sharp_at(f, s, at, r) : quick_at(f, s, at), 1);
}

static float3 toned(float3 c, constant Tone &t) {
    c *= t.gain;
    float y = clamp(dot(c, float3(0.2126, 0.7152, 0.0722)), 1e-5, 0.99999);
    float v = t.lift * pow(y, t.bend), to = v / (v + pow(1 - y, t.bend));
    // Colour thins out towards white as it does on film. A face keeps its colour and never glows.
    float3 off = (c - y) * t.rich * to * (1 - to) / (y * (1 - y));
    // What would still leave the range moves towards the grey of its light. At the bright end it
    // begins a little early, so that no channel goes flat across a lit forehead.
    float over = max3(off.r, off.g, off.b) / (1 - to), least = min3(off.r, off.g, off.b);
    return to + off * min(powr(1 + powr(over, 8), -0.125), to / max(-least, 1e-6));
}

static float round_box(float2 p, float2 size, float r) {
    float2 q = abs(p) - size + r;
    return length(max(q, 0)) + min(max(q.x, q.y), 0.0) - r;
}

// A corner whose curvature grows from nothing, as tight at its middle as a circle of radius `r`.
static float smooth_box(float2 p, float2 size, float r) {
    float e = min(1.528 * r, min(size.x, size.y));
    float2 q = abs(p) - size + e;
    if (min(q.x, q.y) <= 0) return max(q.x, q.y) - e;
    const float n = 3.26;
    float f = pow(pow(q.x, n) + pow(q.y, n), 1 / n);
    float2 slope = pow(q / f, n - 1);
    return (f - e) / length(slope);
}

// How much light a rounded box blocks at `p` when its shadow is blurred by `sigma`. The corner is
// opened up with the blur, which puts a sharp corner at a quarter as a true Gaussian does.
static float cast(float2 p, float2 size, float r, float sigma) {
    float wide = min(max(r, 0.0) + 1.63 * sigma, min(size.x, size.y));
    float d = round_box(p, size, wide) / (sigma * M_SQRT2_F);
    // erfc, Abramowitz and Stegun 7.1.27.
    float a = abs(d);
    float t = 1 + a * (0.278393 + a * (0.230389 + a * (0.000972 + a * 0.078108)));
    float tail = 0.5 / (t * t * t * t);
    return d > 0 ? tail : 1 - tail;
}

// A tight shadow where the box meets the backdrop and wide ones for the room around it.
static float shade(float2 p, float2 size, float r, float unit, float strength) {
    float lit = 1;
    lit *= 1 - strength * 0.36 * cast(p - float2(0, 0.0015) * unit, size, r, 0.0022 * unit);
    lit *= 1 - strength * 0.42 * cast(p - float2(0, 0.0095) * unit, size, r, 0.0120 * unit);
    lit *= 1 - strength * 0.55 * cast(p - float2(0, 0.0290) * unit, size - 0.008 * unit, r, 0.0400 * unit);
    return lit;
}

// Path samples for a layer that travels `d` pixels: one a pixel, so there are no ghosts to see.
static uint steps(float d) {
    return uint(clamp(ceil(d), 6.0, 72.0));
}

static float2 onto(float2 p, float2 middle, float2 center, float zoom) {
    return (p - middle) / zoom + center;
}

// A point of the bicubic patch over a hidden box, `at` 0..1.
static float3 woven(constant float4 *points, float2 at) {
    at = saturate(at);
    float2 far = 1 - at;
    float4 x = float4(far.x * far.x * far.x, 3 * at.x * far.x * far.x, 3 * at.x * at.x * far.x, at.x * at.x * at.x);
    float4 y = float4(far.y * far.y * far.y, 3 * at.y * far.y * far.y, 3 * at.y * at.y * far.y, at.y * at.y * at.y);
    float3 sum = 0;
    for (uint j = 0; j < WEAVE; j++) for (uint i = 0; i < WEAVE; i++) sum += x[i] * y[j] * points[j * WEAVE + i].rgb;
    return sum;
}

// The width of the soft edge of a lit box, a share of half the card's height.
constant float LAMP_EDGE = 0.05;

struct Painter {
    constant Shot &s;
    constant Box *boxes;
    constant float4 *weave;
    Pose was;
    Pose now;
    float2 p;
    float jitter;

    // Instant k of n while the shutter is open. Jitter shows only where the steps are over a pixel.
    float instant(uint k, uint n, float d) const {
        return (k + (d > n ? jitter : 0.5)) / n;
    }

    float3 backdrop(texture2d<float> t) const {
        float2 middle = s.size / 2;
        float2 here = onto(p, middle, now.back_center, now.back_zoom);
        float d = distance((here - was.back_center) * was.back_zoom + middle, p);
        uint n = d < 0.5 || t.get_width() == 1 ? 1 : uint(clamp(ceil(d / 1.5), 2.0, 48.0));
        float3 sum = 0;
        float2 scale = float2(t.get_width(), t.get_height()) / s.size / now.back_zoom;
        float lod = log2(max(max(scale.x, scale.y), 1.0));
        for (uint k = 0; k < n; k++) {
            float a = n == 1 ? 1 : instant(k, n, d);
            float2 q = onto(p, middle, mix(was.back_center, now.back_center, a), mix(was.back_zoom, now.back_zoom, a));
            sum += t.sample(smooth, q / s.size, level(lod)).rgb;
        }
        return sum / n;
    }

    // The picture's colour `c` at `q` from the middle of the card, with what is hidden there covered.
    float3 covered(float3 c, float2 q, float zoom) const {
        if (!with_covers) return c;
        for (uint i = 0; i < s.hidden; i++) {
            constant Box &b = boxes[i];
            float in = b.alpha * saturate(1 - round_box(q - b.at.xy, b.at.zw, b.radius) * zoom);
            if (in > 0) c = mix(c, woven(weave + i * WEAVE * WEAVE, (q - b.at.xy) / b.at.zw * 0.5 + 0.5), in);
        }
        return c;
    }

    // The light that is left at `q` once everything around the lit boxes is dimmed.
    float light(float2 q) const {
        float open = 1;
        for (uint i = s.hidden; i < s.hidden + s.lit; i++) {
            constant Box &b = boxes[i];
            open *= 1 - b.alpha * (1 - smoothstep(0, LAMP_EDGE * s.card.w, round_box(q - b.at.xy, b.at.zw, b.radius)));
        }
        // Eased as the eye sees it. In light alone the edge would glow.
        return pow(1 - s.dark * open, 2.2);
    }

    // The edge of a device `d` away from its picture: black glass, then a band of metal that is rounded
    // and so catches the light along its middle. Premultiplied.
    float4 bezel(float d, float zoom) const {
        float band = 0.14 * s.bezel, from_middle = d - s.bezel + band;
        float turned = from_middle / band;
        float3 metal = float3(0.95, 0.95, 1) * (0.030 + 0.075 * saturate(1 - turned * turned));
        float3 c = mix(float3(0.0030, 0.0030, 0.0036), metal, saturate((from_middle + band) * zoom + 0.5));
        return saturate(0.5 - (from_middle - band) * zoom) * float4(c, 1);
    }

    // How far `q` from the middle of the card is outside of what shows of it.
    float card_edge(float2 q, float2 pane) const {
        return round_box(float2(q.x - pane.x, q.y), float2(pane.y, s.card.w), s.radius);
    }

    // The recorded picture in its bezel, premultiplied.
    float4 picture(Film f, float2 per, float2 mid, float mid_zoom, float2 mid_pane, float d) const {
        float4 out = 0;
        float blurred = smoothstep(1.0, 3.0, d);
        if (blurred < 1) {
            float2 q = onto(p, s.size / 2, mid, mid_zoom) - s.card.xy;
            float edge = card_edge(q, mid_pane);
            float a = saturate(0.5 - edge * mid_zoom);
            if (a > 0) out = (1 - blurred) * a * float4(covered(sharp_at(f, s.screen, s.screen.part.xy + (q + s.card.zw) * per, per.y / mid_zoom), q, mid_zoom), 1);
            if (with_bezel && a < 1) out += (1 - blurred) * (1 - a) * bezel(edge, mid_zoom);
        }
        if (blurred > 0) {
            uint n = steps(d);
            float4 sum = 0;
            for (uint k = 0; k < n; k++) {
                float a = instant(k, n, d);
                float zoom = mix(was.zoom, now.zoom, a);
                float2 q = onto(p + spread(k) - 0.5, s.size / 2, mix(was.center, now.center, a), zoom) - s.card.xy;
                float edge = card_edge(q, mix(was.pane, now.pane, a));
                float in = saturate(0.5 - edge * zoom);
                if (in > 0) sum += in * float4(covered(quick_at(f, s.screen, s.screen.part.xy + (q + s.card.zw) * per), q, zoom), 1);
                if (with_bezel && in < 1) sum += (1 - in) * bezel(edge, zoom);
            }
            out += blurred * sum / n;
        }
        return out;
    }

    // A thin line round a faint disc, with a soft dark edge so that white shows on white.
    float4 ring(float2 mid, float zoom) const {
        float d = (length(onto(p, s.size / 2, mid, zoom) - s.ring) - s.ring_radius) * zoom;
        float w = s.ring_width * zoom / 2, soft = 1.2 * w + 1.5;
        float a = s.ring_rgba.a * max(1 - smoothstep(w - 0.75, w + 0.75, abs(d)), 0.03 * saturate(0.5 - d));
        float dark = s.ring_rgba.a * 0.6 * exp(-d * d / (2 * soft * soft));
        return float4(s.ring_rgba.rgb * a, a + (1 - a) * dark);
    }

    float4 pointer(texture2d<float> t) const {
        float2 middle = s.size / 2;
        float2 from = (was.tip - was.center) * was.zoom + middle;
        float2 to = (now.tip - now.center) * now.zoom + middle;
        float from_size = was.cur_scale * was.zoom, to_size = now.cur_scale * now.zoom;
        float big = max(from_size, to_size);
        float2 lo = min(from, to) + min(s.cursor.xy, 0) * big - 1;
        float2 hi = max(from, to) + max(s.cursor.xy + s.cursor.zw, 0) * big + 1;
        if (any(p < lo) || any(p > hi)) return 0;
        float d = distance(from, to);
        uint n = d < 0.5 ? 1 : steps(d);
        float4 sum = 0;
        for (uint k = 0; k < n; k++) {
            float a = n == 1 ? 1 : instant(k, n, d);
            float size = mix(from_size, to_size, a);
            float2 uv = ((p - mix(from, to, a)) / size - s.cursor.xy) / s.cursor.zw;
            if (any(uv < 0) || any(uv > 1)) continue;
            float r = s.cursor_texels.y / (s.cursor.w * size);
            sum += n == 1 && r < 1 ? max(resample(t, uv * s.cursor_texels, 1), 0) : t.sample(smooth, uv, level(log2(max(r, 1.0))));
        }
        return sum / n * s.cur_alpha;
    }

    float cam_edge(float2 q, float2 size, float r) const {
        return s.cam_squircle > 0.5 ? smooth_box(q, size, r) : round_box(q, size, r);
    }

    // Lays the bubble over `under`.
    float3 bubble(Film f, float3 under) const {
        float4 from = was.cam, to = now.cam;
        float reach = 0.13 * s.size.y;
        if (any(p < min(from.xy - from.zw, to.xy - to.zw) - reach) || any(p > max(from.xy + from.zw, to.xy + to.zw) + reach)) return under;

        // The part of the bubble under this pixel was here when the shutter opened.
        float2 before = from.xy + (p - to.xy) * from.zw / to.zw;
        float d = distance(before, p);
        uint n = d < 0.75 ? 1 : steps(d);
        float2 texels = (s.cam_uv.zw - s.cam_uv.xy) * s.camera.size;
        float r = abs(texels.y) / (2 * to.w);
        float4 sum = 0;
        for (uint k = 0; k < n; k++) {
            float a = n == 1 ? 1 : instant(k, n, d);
            float4 cam = mix(from, to, a);
            float radius = mix(was.cam_radius, now.cam_radius, a);
            float2 q = p + (n == 1 ? 0 : spread(k) - 0.5) - cam.xy;
            float edge = cam_edge(q, cam.zw, radius);
            float in = saturate(0.5 - edge);
            if (in <= 0) continue;
            float2 at = s.cam_uv.xy * s.camera.size + (q / cam.zw * 0.5 + 0.5) * texels;
            float4 c = cam_at(f, s.camera, at, r, n == 1);
            if (s.toned && c.a > 0) c.rgb = toned(c.rgb / c.a, s.tone) * c.a;
            if (s.cam_border > 0) c.rgb = mix(c.rgb, s.cam_border_rgba.rgb, s.cam_border_rgba.a * saturate(0.5 + edge + s.cam_border));
            sum += in * c;
        }
        sum /= n;
        float4 mid = mix(from, to, 0.5);
        float lit = shade(p - mid.xy, mid.zw, mix(was.cam_radius, now.cam_radius, 0.5), min(s.size.y, 5 * mid.w), s.cam_shadow);
        float3 over = under * lit * (1 - sum.a) + sum.rgb;
        return mix(under, over, s.cam_alpha);
    }

    // How much of what lies on the picture shows here. Where the picture is cut off, so is everything on it.
    float inside() const {
        if (now.pane.y >= s.card.z) return 1;
        return saturate(0.5 - card_edge(onto(p, s.size / 2, now.center, now.zoom) - s.card.xy, now.pane) * now.zoom);
    }

    // The canvas without the camera. The alpha is how much of it is the recorded picture.
    float4 canvas(Film screen, texture2d<float> back, texture2d<float> cursor, bool dimmed) const {
        // How far the canvas point under this pixel moved while the shutter was open.
        float2 middle = s.size / 2, here = onto(p, middle, now.center, now.zoom);
        float d = distance((here - was.center) * was.zoom + middle, p);
        float2 mid = (was.center + now.center) / 2, pane = (was.pane + now.pane) / 2;
        float zoom = (was.zoom + now.zoom) / 2;

        float4 card = picture(screen, (s.screen.part.zw - s.screen.part.xy) / (2 * s.card.zw), mid, zoom, pane, d);
        float3 color = card.rgb;
        if (card.a < 1) {
            float edge = with_bezel ? s.bezel : 0;
            float lit = s.shadow > 0 ? shade(onto(p, middle, mid, zoom) - s.card.xy - float2(pane.x, 0), float2(pane.y, s.card.w) + edge, s.radius + edge, s.size.y, s.shadow) : 1;
            color += (1 - card.a) * lit * backdrop(back);
        }
        if (dimmed) color *= light(onto(p, middle, mid, zoom) - s.card.xy);
        if (s.ring_rgba.a > 0) {
            float4 r = ring(mid, zoom) * inside();
            color = color * (1 - r.a) + r.rgb;
        }
        if (s.cur_alpha > 0) {
            float4 c = pointer(cursor) * inside();
            color = color * (1 - c.a) + c.rgb;
        }
        return float4(color, card.a);
    }

    // Lays a loupe over `under`. What it shows is never dimmed, for it is there to be read.
    float4 loupe(constant Loupe &l, Film screen, texture2d<float> back, texture2d<float> cursor, float4 under) const {
        float4 mid = mix(l.was_at, l.now_at, 0.5), way = abs(l.now_at - l.was_at);
        float unit = min(s.size.y, 5 * mid.w);
        if (any(abs(p - mid.xy) > mid.zw + (way.xy + way.zw) / 2 + 0.13 * unit)) return under;
        float d = length(way.xy + way.zw);
        uint n = d < 0.75 ? 1 : steps(d);
        float in = 0;
        for (uint k = 0; k < n; k++) {
            float4 at = mix(l.was_at, l.now_at, n == 1 ? 1 : instant(k, n, d));
            in += saturate(0.5 - round_box(p - at.xy, at.zw, l.radius)) / n;
        }
        under.rgb *= shade(p - mid.xy, mid.zw, l.radius, unit, l.rim);
        if (in <= 0) return under;
        Painter glass { s, boxes, weave, was, now, p, jitter };
        glass.was.center = l.was_center, glass.was.zoom = l.was_zoom;
        glass.now.center = l.now_center, glass.now.zoom = l.now_zoom;
        float4 seen = glass.canvas(screen, back, cursor, false);
        // On the move the rim would smear into a grey band, so it comes when the loupe has all but landed.
        float rim = saturate(0.5 + round_box(p - l.now_at.xy, l.now_at.zw, l.radius) + max(1.0, 0.0014 * s.size.y));
        seen.rgb = mix(seen.rgb, 1, 0.4 * l.rim * rim * (1 - smoothstep(0.0, 8.0, d)));
        return mix(under, seen, in);
    }
};

fragment float4 compose(Corner in [[stage_in]], constant Shot &s [[buffer(0)]],
                        constant Box *boxes [[buffer(1)]], constant float4 *weave [[buffer(2)]], constant Loupe *loupes [[buffer(3)]],
                        texture2d<float> back [[texture(0)]],
                        texture2d<float> screen_luma [[texture(1)]], texture2d<float> screen_chroma [[texture(2)]],
                        texture2d<float> cam_luma [[texture(3)]], texture2d<float> cam_chroma [[texture(4)]],
                        texture2d<float> cursor [[texture(5)]], texture2d<float> callouts [[texture(6), function_constant(with_callouts)]]) {
    float2 p = in.position.xy;
    float grain = noise(p);
    Painter paint { s, boxes, weave, s.was, s.now, p, grain };
    Film screen { screen_luma, screen_chroma };
    float4 color = paint.canvas(screen, back, cursor, with_covers && s.lit > 0);
    if (with_covers) for (uint i = 0; i < s.loupes; i++) color = paint.loupe(loupes[i], screen, back, cursor, color);
    if (with_callouts) {
        float4 over = callouts.read(uint2(p)) * paint.inside();
        if (over.a > 0) color = float4(decode(encode(color.rgb) * (1 - over.a) + over.rgb), mix(color.a, 1, over.a));
    }
    if (s.cam_alpha > 0) color.rgb = paint.bubble({ cam_luma, cam_chroma }, color.rgb);

    color.rgb = encode(color.rgb);
    // Half a step each way turns banding into grain and leaves exact colours exact.
    if (s.levels > 0) return float4(color.rgb + (grain - 0.5) * 0.98 / s.levels, 1);
    // Left to `planes`, which is told how much of the smooth backdrop shows here.
    return float4(color.rgb, 1 - color.a);
}

// Five colours melted together: soft pools placed by the seed, bent by slow waves, mixed where the
// eye sees even steps.
fragment float4 mesh(Corner in [[stage_in]], constant Mesh &m [[buffer(0)]]) {
    float2 p = float2(in.uv.x * m.aspect, in.uv.y);
    float turn = m.seed * 6.2831853;
    float2 q = p;
    q += 0.17 * float2(sin(2.1 * p.y + turn * 1.0), cos(1.9 * p.x + turn * 1.7));
    q += 0.09 * float2(sin(4.3 * q.y + turn * 2.3 + 1.0), cos(3.7 * q.x - turn * 1.3));

    const float2 home[4] = { float2(0.12, 0.10), float2(0.88, 0.22), float2(0.74, 0.94), float2(0.16, 0.90) };
    const float reach[4] = { 0.62, 0.56, 0.60, 0.50 };
    float3 sum = to_oklab(m.rgb[0].rgb) * 0.22;
    float total = 0.22;
    for (int i = 0; i < 4; i++) {
        float a = turn + i * 1.9;
        float2 at = home[i] + 0.16 * float2(cos(a), sin(a * 1.3));
        float2 to = (q - at * float2(m.aspect, 1)) / (reach[i] * float2(mix(1.0, m.aspect, 0.55), 1));
        float w = exp(-1.9 * dot(to, to));
        sum += w * to_oklab(m.rgb[i + 1].rgb);
        total += w;
    }
    return float4(max(from_oklab(sum / total), 0), 1);
}

// Fills the target with the middle of a picture.
fragment float4 fill(Corner in [[stage_in]], constant float2 &part [[buffer(0)]], texture2d<float> t [[texture(0)]]) {
    float2 size = float2(t.get_width(), t.get_height());
    float r = length(dfdy(in.uv)) * part.y * size.y;
    return max(resample(t, ((in.uv - 0.5) * part + 0.5) * size, r), 0);
}

constexpr sampler folded(filter::linear, mip_filter::linear, address::mirrored_repeat);

fragment float4 blur(Corner in [[stage_in]], constant Blur &b [[buffer(0)]], texture2d<float> t [[texture(0)]]) {
    int n = int(ceil(3 * b.sigma));
    float3 sum = 0;
    float total = 0;
    for (int i = -n; i <= n; i++) {
        float w = exp(-0.5 * i * i / (b.sigma * b.sigma));
        sum += w * t.sample(folded, in.uv + i * b.step, level(b.lod)).rgb;
        total += w;
    }
    return float4(sum / total, 1);
}

// Encoded RGB to luma and chroma. Chroma sits on the left luma column, between rows when halved.
// Only the backdrop is dithered: flat windows round to flat codes, which cost an encoder nothing.
kernel void planes(uint2 at [[thread_position_in_grid]], constant Planes &p [[buffer(0)]],
                   texture2d<float> rgb [[texture(0)]],
                   texture2d<float, access::write> luma [[texture(1)]], texture2d<float, access::write> chroma [[texture(2)]]) {
    uint2 last = uint2(rgb.get_width(), rgb.get_height()) - 1;
    uint2 corner = uint2(at.x * 2, at.y * p.rows);
    float4 sum = 0;
    for (uint y = 0; y < p.rows; y++) {
        for (int x = -1; x < 2; x++) {
            uint2 px = uint2(uint(clamp(int(corner.x) + x, 0, int(last.x))), corner.y + y);
            float4 c = rgb.read(px);
            sum += (x == 0 ? 0.5 : 0.25) * c;
            if (x < 0) continue;
            float grain = (noise(float2(px)) - 0.5) * c.a;
            luma.write(round(dot(float4(c.rgb, 1), p.y) + grain) * p.scale, px);
        }
    }
    float4 c = sum / p.rows;
    float2 grain = (float2(noise(float2(at) + 17), noise(float2(at) + 43)) - 0.5) * c.a;
    c.a = 1;
    chroma.write(float4(round(float2(dot(c, p.cb), dot(c, p.cr)) + grain) * p.scale, 0, 0), at);
}

// Encoded RGB to palette entries. Each pixel takes one of the two colours it lies between, as often
// as it lies near each, and the choice depends only on where it is, so still parts stay still.
kernel void index(uint2 at [[thread_position_in_grid]], constant Palette &p [[buffer(0)]],
                  texture2d<float> rgb [[texture(0)]], texture2d<uint, access::write> out [[texture(1)]]) {
    float3 c = to_oklab(decode(saturate(rgb.read(at).rgb)));
    uint near = 0;
    float best = INFINITY;
    for (uint i = 0; i < p.count; i++) {
        float d = distance_squared(c, p.rgb[i].rgb);
        if (d < best) { best = d; near = i; }
    }
    uint other = near;
    float share = 0;
    float cost = best;
    for (uint i = 0; i < p.count; i++) {
        float3 along = p.rgb[i].rgb - p.rgb[near].rgb;
        float len = dot(along, along);
        if (len == 0) continue;
        float t = clamp(dot(c - p.rgb[near].rgb, along) / len, 0.0, 0.5);
        float miss = distance_squared(c, p.rgb[near].rgb + t * along) + 0.06 * t * len;
        if (miss < cost) { cost = miss; other = i; share = t; }
    }
    out.write(noise(float2(at)) < share ? other : near, at);
}

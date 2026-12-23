// The drawn backdrops. Each takes five colours, back to front, and a seed that bends it. Light and shade scale a
// whole OKLab colour, so that a shadow is not more colourful than what it falls on.

// 0..4 along the five colours, mixed where the eye sees even steps.
static float3 ramp(constant Mesh &m, float x) {
    x = clamp(x, 0.0, 4.0);
    int i = min(int(x), 3);
    return mix(to_oklab(m.rgb[i].rgb), to_oklab(m.rgb[i + 1].rgb), smoothstep(0.0, 1.0, x - i));
}

static float4 drawn(float3 lab) { return float4(max(from_oklab(lab), 0), 1); }

// The middle of the canvas is 0. A wide canvas ends at 0.8 to its sides, a tall one at 0.5 above and below, and
// everything between shows as much of the scene as fits.
static float2 place(Corner in, constant Mesh &m) {
    return (in.uv - 0.5) * float2(m.aspect, 1) / max(m.aspect / 1.6, 1.0);
}

// Cloth in long folds. Each is lit at its upper edge and falls away into the shadow of the next.
fragment float4 silk(Corner in [[stage_in]], constant Mesh &m [[buffer(0)]]) {
    float2 p = place(in, m);
    float turn = m.seed * 6.2831853;
    float2 q = p;
    q += 0.20 * float2(sin(2.6 * p.y + turn), cos(2.2 * p.x + turn * 1.7));
    q += 0.07 * float2(sin(5.1 * q.y - turn * 1.3), cos(4.3 * q.x + turn * 0.6));
    float t = 3.1 * (q.y * 0.86 + q.x * 0.62) + 0.55 * sin(2.4 * q.x - 1.2 * q.y + turn) + 8;
    float n = floor(t), f = t - n;
    float drift = 0.5 + 0.5 * sin(n * 2.4 + turn + 1.5 * p.x);
    float3 c = ramp(m, 0.15 + 2.5 * pow(1 - f, 1.5) * (0.55 + 0.45 * drift) + 0.4 * smoothstep(1.0, 0.62, f));
    c = mix(c, ramp(m, 4.0), 0.65 * exp(-f * 26.0) * (0.35 + 0.65 * drift));
    // The edge of the next fold, over one pixel.
    float3 next = mix(ramp(m, 2.1), ramp(m, 4.0), 0.4);
    return drawn(mix(next, c, saturate((1 - f) / max(fwidth(t), 1e-5))));
}

// Hills behind hills, the nearest in front, each lit along its crest.
fragment float4 waves(Corner in [[stage_in]], constant Mesh &m [[buffer(0)]]) {
    float2 p = place(in, m);
    float turn = m.seed * 6.2831853;
    float3 c = mix(ramp(m, 4.0), ramp(m, 3.2), smoothstep(-0.55, 0.12, p.y + 0.12 * sin(1.7 * p.x + turn)));
    const int count = 6;
    for (int i = 0; i < count; i++) {
        float k = float(i) / (count - 1), a = turn * 1.3 + i * 1.7;
        float crest = -0.24 + 0.60 * k + (0.13 - 0.03 * k) * sin(p.x * (2.3 + 0.5 * k) + a) + 0.045 * sin(p.x * 4.9 - a * 1.4);
        float d = p.y - crest, w = fwidth(d);
        // The shadow that it throws on what is behind it.
        c *= 1 - 0.18 * exp(-max(-d, 0.0) * 13.0) * (0.4 + 0.6 * k);
        float deep = smoothstep(0.0, 1.0, saturate(d / (0.42 - 0.12 * k)));
        float3 body = ramp(m, mix(3.3 - 2.3 * k, 2.0 - 2.0 * k, deep));
        body *= 1 + 0.14 * exp(-max(d, 0.0) * 34.0);
        c = mix(c, body, smoothstep(-0.7 * w, 0.7 * w, d));
    }
    return drawn(c);
}

// Blades of light that open like a fan from a point below the canvas.
static float3 blade(constant Mesh &m, float n, float reach) {
    return ramp(m, 0.15 + 3.4 * saturate(reach * 0.75 + 0.35 * (0.5 + 0.5 * sin(n * 1.9 + m.seed * 12.566)) - 0.05));
}
fragment float4 rays(Corner in [[stage_in]], constant Mesh &m [[buffer(0)]]) {
    float2 p = place(in, m);
    float2 to = p - float2(-0.55 + 1.1 * m.seed, 0.86);
    float far = length(to);
    float t = atan2(to.x, -to.y) * 5.2 + 0.32 * sin(3.0 * far + m.seed * 6.2831853) + 20;
    float n = floor(t), f = t - n;
    float reach = smoothstep(0.25, 1.65, far);
    // Each lies on the next one: bright along its own edge, with a soft shadow beside that.
    float3 mine = blade(m, n, reach) * (1 + 0.12 * f * f * f * reach - 0.17 * exp(-f * 5.0));
    float3 next = blade(m, n + 1, reach) * 0.83;
    return drawn(mix(next, mine, saturate((1 - f) / max(fwidth(t), 1e-5))));
}

// A flower from close by, its heart below the canvas. Each petal lies on the one before it.
fragment float4 petals(Corner in [[stage_in]], constant Mesh &m [[buffer(0)]]) {
    float2 p = place(in, m);
    float turn = m.seed * 6.2831853;
    float3 c = mix(ramp(m, 0.0), ramp(m, 0.8), smoothstep(0.5, -0.6, p.y + 0.35 * p.x));
    float2 heart = float2(0.12 * cos(turn), 0.62);
    const int count = 11;
    for (int i = 0; i < count; i++) {
        // From both sides towards the middle, so that the last one stands in front.
        float k = float(i) / (count - 1), side = i % 2 ? 1.0 : -1.0;
        float a = side * mix(1.35, 0.0, pow(k, 0.85)) + 0.10 * sin(turn + i * 2.1);
        float size = mix(1.25, 0.74, k) * (1 + 0.06 * sin(turn * 1.7 + i));
        float2 q = p - heart;
        q = float2(cos(a) * q.x + sin(a) * q.y, sin(a) * q.x - cos(a) * q.y) / size;
        // Now 0, 0 is the heart and 0, 1 the tip.
        float wide = 0.13 + 0.17 * smoothstep(-0.1, 0.9, q.y);
        float across = (q.x + 0.07 * side * sin(3.0 * q.y)) / wide;
        float edge = length(float2(across, (q.y - 0.52) / 0.50)) - 1;
        float d = edge * wide * size;
        c *= 1 - 0.20 * exp(-max(d, 0.0) * 17.0);
        float3 body = ramp(m, 0.6 + 3.0 * smoothstep(0.1, 1.0, q.y) * (0.74 + 0.26 * k) + 0.4 * side * across * (1 - 0.6 * k));
        body *= 1 + 0.10 * exp(min(d, 0.0) * 40.0) - 0.05 * exp(-abs(across) * 9.0) * saturate(1 - q.y);
        c = mix(c, body, saturate(0.5 - edge / max(fwidth(edge), 1e-5)));
    }
    return drawn(c);
}

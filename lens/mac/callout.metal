// Words and arrows on the picture, premultiplied and in encoded values, as everything drawn by hand is.

// How far the point under `p` came while the shutter was open.
static float travelled(constant Mark &m, float2 p) {
    float2 middle = m.size / 2;
    return distance((onto(p, middle, m.now_center, m.now_zoom) - m.was_center) * m.was_zoom + middle, p);
}

// Instant k of n while it was open.
static float2 passed(constant Mark &m, float2 p, uint k, uint n, float d, thread float &zoom) {
    float a = n == 1 ? 1 : (k + (d > n ? noise(p) : 0.5)) / n;
    zoom = mix(m.was_zoom, m.now_zoom, a);
    return onto(p, m.size / 2, mix(m.was_center, m.now_center, a), zoom);
}

fragment float4 letters(Corner in [[stage_in]], constant Mark &m [[buffer(0)]], texture2d<float> sharp [[texture(0)]], texture2d<float> soft [[texture(1)]]) {
    float2 p = in.position.xy, texels = float2(sharp.get_width(), sharp.get_height());
    float d = travelled(m, p);
    uint n = d < 0.5 ? 1 : steps(d);
    float4 sum = 0;
    float shadow = 0;
    for (uint k = 0; k < n; k++) {
        float zoom;
        float2 uv = (passed(m, p, k, n, d, zoom) - m.at.xy) / m.at.zw * 0.5 + 0.5;
        if (any(uv < 0) || any(uv > 1)) continue;
        sum += n == 1 ? resample(sharp, uv * texels, texels.y / (2 * m.at.w * zoom)) : sharp.sample(smooth, uv);
        shadow += soft.sample(smooth, uv).a;
    }
    float4 c = saturate(sum / n);
    c.rgb = min(c.rgb, c.a);
    c.a += (1 - c.a) * shadow / n;
    return c * m.alpha;
}

// Distance from `p` to the curve, and how far along it that is.
static float2 to_curve(float2 p, float2 a, float2 b, float2 c) {
    float2 v = b - a, u = a - 2 * b + c, w = a - p;
    float uu = dot(u, u), long_ = distance_squared(a, c);
    if (uu < 1e-4 * long_ || long_ < 1e-4) {
        float t = saturate(dot(p - a, c - a) / max(long_, 1e-6));
        return float2(distance(p, mix(a, c, t)), t);
    }
    // Where the way to `p` stands upright on the curve: a cubic, solved as Cardano did.
    float k = 1 / uu, kx = k * dot(v, u), ky = k * (2 * dot(v, v) + dot(w, u)) / 3, kz = k * dot(w, v);
    float q = ky - kx * kx, r = kx * (2 * kx * kx - 3 * ky) + kz, h = r * r + 4 * q * q * q;
    float3 t;
    if (h >= 0) {
        float2 x = (float2(sqrt(h), -sqrt(h)) - r) / 2, root = sign(x) * pow(abs(x), 1.0 / 3);
        t = saturate(root.x + root.y - kx);
    } else {
        float z = sqrt(-q), turn = acos(clamp(r / (2 * q * z), -1.0, 1.0)) / 3;
        t = saturate(float3(2 * cos(turn), -cos(turn) - sqrt(3.0) * sin(turn), -cos(turn) + sqrt(3.0) * sin(turn)) * z - kx);
    }
    float2 best = float2(INFINITY, 0);
    for (int i = 0; i < 3; i++) {
        float off = length(w + (2 * v + u * t[i]) * t[i]);
        if (off < best.x) best = float2(off, t[i]);
    }
    return best;
}

static float to_line(float2 p, float2 a, float2 b) {
    float2 way = b - a;
    return distance(p, a + way * saturate(dot(p - a, way) / max(dot(way, way), 1e-6)));
}

fragment float4 arrow(Corner in [[stage_in]], constant Mark &m [[buffer(0)]]) {
    float2 p = in.position.xy;
    float d = travelled(m, p);
    uint n = d < 0.5 ? 1 : steps(d);
    float body = 0, edge = 0, shadow = 0;
    for (uint k = 0; k < n; k++) {
        float zoom;
        float2 q = passed(m, p, k, n, d, zoom), near = to_curve(q, m.curve[0], m.curve[1], m.curve[2]);
        float off = near.x - mix(m.tail, m.tip, near.y);
        off = min(off, min(to_line(q, m.curve[2], m.barbs[0]), to_line(q, m.curve[2], m.barbs[1])) - m.tip);
        body += saturate(0.5 - off * zoom);
        edge += saturate(0.5 - (off - m.edge) * zoom);
        // As that of the words: it falls down a little, and is widest where the arrow is.
        q.y -= 2 * m.edge;
        near = to_curve(q, m.curve[0], m.curve[1], m.curve[2]);
        float far = min(near.x, min(to_line(q, m.curve[2], m.barbs[0]), to_line(q, m.curve[2], m.barbs[1]))) / (6.5 * m.edge);
        shadow += 0.3 * exp(-far * far);
    }
    float4 c = mix(m.rim, m.ink, edge > 0 ? body / edge : 0) * edge / n;
    c.a += (1 - c.a) * shadow / n;
    return c * m.alpha;
}

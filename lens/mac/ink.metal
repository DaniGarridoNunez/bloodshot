// What is drawn over the picture: the colour of what hides it, and text.

// Finds the control points for each hidden box from the picture around it. Nothing under any hidden
// box is ever read, so nothing about it can be told from the colour.
kernel void weave(uint2 at [[thread_position_in_grid]], constant Loom &l [[buffer(0)]],
                  constant Box *boxes [[buffer(1)]], device float4 *out [[buffer(2)]],
                  texture2d<float> luma [[texture(0)]], texture2d<float> chroma [[texture(1)]]) {
    constant Box &b = boxes[at.y];
    float2 here = (float2(at.x % WEAVE, at.x / WEAVE) / (WEAVE - 1) * 2 - 1) * b.at.zw;
    const uint along = 48, deep = 4;
    float wide = max(0.5 * min(b.at.z, b.at.w), 0.012 * l.card.y);
    float soft = 0.3 * min(b.at.z, b.at.w);
    float3 sum = 0;
    float total = 0;
    for (uint side = 0; side < 4; side++) for (uint i = 0; i < along; i++) for (uint j = 0; j < deep; j++) {
        float u = ((i + 0.5) / along * 2 - 1), out_by = (j + 0.5) / deep * wide;
        float2 q = side < 2 ? float2(u * b.at.z, b.at.w + out_by) : float2(b.at.z + out_by, u * b.at.w);
        if (side & 1) q = -q;
        float2 on = b.at.xy + q;
        if (any(abs(on) > l.card)) continue;
        bool secret = false;
        for (uint k = 0; k < l.hidden; k++) secret |= round_box(on - boxes[k].at.xy, boxes[k].at.zw, boxes[k].radius) < 0;
        if (secret) continue;
        // Each side counts by its length, so that long lines of samples are not outvoted by short ones.
        float w = (side < 2 ? b.at.z : b.at.w) / (distance_squared(q, here) + soft * soft);
        sum += w * encode(quick_at({ luma, chroma }, l.screen, mix(l.screen.part.xy, l.screen.part.zw, (on + l.card) / (2 * l.card))));
        total += w;
    }
    float3 c = total > 0 ? sum / total : 0.2;
    // A step away from the page, so that one sees that something is hidden here.
    c = dot(c, float3(0.2126, 0.7152, 0.0722)) > 0.5 ? c * 0.93 : mix(c, 1, 0.09);
    out[at.y * WEAVE * WEAVE + at.x] = float4(decode(c), 1);
}

static float4 texel(texture2d<float> t, int2 at) {
    return any(at < 0) || at.x >= int(t.get_width()) || at.y >= int(t.get_height()) ? 0 : t.read(uint2(at));
}

// The caption, with the words in the light that are being said.
static float4 spoken(texture2d<float> picture, texture2d<float> words, int2 at, Glow g, float3 light) {
    float4 c = texel(picture, at);
    if (g.much[0] + g.much[1] == 0) return c;
    float4 w = texel(words, at);
    uint word = uint(w.g * 255 + 0.5);
    float lit = word == 0 ? 0 : word == g.word[0] ? g.much[0] : word == g.word[1] ? g.much[1] : 0;
    return float4(c.rgb + w.r * lit * light, c.a);
}

// A text that changes into another one. What both have in common stays as it is.
fragment float4 ink(float4 at [[position]], constant Sheet &s [[buffer(0)]], texture2d<float> was [[texture(0)]], texture2d<float> now [[texture(1)]],
                    texture2d<float> was_words [[texture(2)]], texture2d<float> now_words [[texture(3)]]) {
    float4 a = spoken(was, was_words, int2(at.xy) - s.at[0], s.glow[0], s.light.rgb), b = spoken(now, now_words, int2(at.xy) - s.at[1], s.glow[1], s.light.rgb);
    return s.alpha * mix(a, b, s.later);
}

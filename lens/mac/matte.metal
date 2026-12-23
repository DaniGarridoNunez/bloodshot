#include <metal_stdlib>
using namespace metal;

constexpr sampler flat(filter::linear, address::clamp_to_edge);

// The camera picture at `uv`, as sRGB values.
static float3 seen(texture2d<float> luma, texture2d<float> chroma, constant Source &s, float2 uv) {
    float2 half_at = (uv * s.size - s.chroma) / 2 + 0.5;
    return saturate((s.to_rgb * float4(luma.sample(flat, uv).r, chroma.sample(flat, half_at / s.size * 2).rg, 1)).rgb);
}

static float3 to_linear(float3 c) { return select(pow((c + 0.055) / 1.055, 2.4), c / 12.92, c <= 0.04045); }

static float share(texture2d<float> mask, constant Cut_out &c, float2 uv) { return saturate(mask.sample(flat, uv).r * c.level.x + c.level.y); }

// Making a mask.

// What the filter learns from: the picture and the rough mask, both small.
kernel void lesson(texture2d<float> luma [[texture(0)]], texture2d<float> chroma [[texture(1)]], texture2d<float> rough [[texture(2)]],
                   texture2d<float, access::write> picture [[texture(3)]], texture2d<float, access::write> mask [[texture(4)]],
                   constant Cut_out &c [[buffer(0)]], uint2 at [[thread_position_in_grid]]) {
    float2 size = float2(picture.get_width(), picture.get_height()), uv = (float2(at) + 0.5) / size;
    float3 sum = 0;
    for (int i = 0; i < 4; i++) sum += seen(luma, chroma, c.camera, uv + (float2(i & 1, i >> 1) - 0.5) / size / 2);
    picture.write(float4(sum / 4, 1), at);
    mask.write(rough.sample(flat, uv).r, at);
}

kernel void whole(texture2d<float> luma [[texture(0)]], texture2d<float> chroma [[texture(1)]], texture2d<float, access::write> out [[texture(2)]],
                  constant Cut_out &c [[buffer(0)]], uint2 at [[thread_position_in_grid]]) {
    out.write(float4(seen(luma, chroma, c.camera, (float2(at) + 0.5) / c.camera.size), 1), at);
}

// Takes the haze off a filtered mask, holds it still where it only trembles, and writes it as a video frame.
kernel void settle(texture2d<float> fine [[texture(0)]], texture2d<float> rough [[texture(1)]], texture2d<float> before [[texture(2)]],
                   texture2d<float, access::write> luma [[texture(3)]], texture2d<float, access::write> chroma [[texture(4)]],
                   constant Cut_out &c [[buffer(0)]], uint2 at [[thread_position_in_grid]]) {
    float2 size = float2(luma.get_width(), luma.get_height()), uv = (float2(at) + 0.5) / size;
    float a = smoothstep(0.1, 0.9, fine.sample(flat, uv).r);
    // The filter may move an edge, not make one: nothing appears or goes missing far from the rough one.
    float lo = 1, hi = 0;
    const float reach = 0.012;
    for (int i = 0; i < 9; i++) {
        float m = rough.sample(flat, uv + (float2(i % 3, i / 3) - 1) * reach * float2(size.y / size.x, 1)).r;
        lo = min(lo, m);
        hi = max(hi, m);
    }
    a = clamp(a, saturate(lo * 5 - 4), saturate(hi * 5));
    if (c.flag) {
        float was = share(before, c, uv);
        a = mix(was, a, mix(0.35, 1.0, smoothstep(0.03, 0.2, abs(a - was))));
    }
    luma.write((16 + 219 * a) / 255, at);
    if (all(at % 2 == 0)) chroma.write(float4(128.0 / 255), at / 2);
}

// Using it.

// The room alone, small. Alpha is how much of it is seen, so that the person never bleeds into the blur.
kernel void behind(texture2d<float> luma [[texture(0)]], texture2d<float> chroma [[texture(1)]], texture2d<float> mask [[texture(2)]],
                   texture2d<float, access::write> out [[texture(3)]], constant Cut_out &c [[buffer(0)]], uint2 at [[thread_position_in_grid]]) {
    float2 size = float2(out.get_width(), out.get_height()), uv = (float2(at) + 0.5) / size;
    float4 sum = 0;
    for (int i = 0; i < 4; i++) {
        float2 q = uv + (float2(i & 1, i >> 1) - 0.5) / size / 2;
        float seen_ = pow(1 - share(mask, c, q), 3);
        sum += float4(to_linear(seen(luma, chroma, c.camera, q)) * seen_, seen_);
    }
    out.write(sum / 4, at);
}

// As a wide open lens would show it: every point becomes an even disc.
kernel void bokeh(texture2d<float> room [[texture(0)]], texture2d<float, access::write> out [[texture(1)]], uint2 at [[thread_position_in_grid]]) {
    float2 size = float2(out.get_width(), out.get_height());
    const float radius = 0.045 * size.y;
    const int taps = 112;
    float4 sum = 0;
    for (int i = 0; i < taps; i++) {
        float a = i * 2.39996323;
        sum += room.sample(flat, (float2(at) + 0.5 + radius * sqrt((i + 0.5) / taps) * float2(cos(a), sin(a))) / size);
    }
    // Deep inside the person nothing of the room is near, and nothing of it is needed.
    out.write(float4(sum.rgb / max(sum.a, 1e-3), 1), at);
}

// The person before nothing, or before the blurred room, in linear light with premultiplied alpha.
kernel void person(texture2d<float> luma [[texture(0)]], texture2d<float> chroma [[texture(1)]], texture2d<float> mask [[texture(2)]],
                   texture2d<float> blurred [[texture(3)]], texture2d<float, access::write> out [[texture(4)]],
                   constant Cut_out &c [[buffer(0)]], uint2 at [[thread_position_in_grid]]) {
    float2 uv = (float2(at) + 0.5) / c.camera.size;
    float a = share(mask, c, uv);
    float3 rgb = to_linear(seen(luma, chroma, c.camera, uv));
    if (a > 0 && a < 0.98) {
        // A pixel on the rim has the old background in it. Its own colour is that of the person next to it.
        float3 sum = 0;
        float total = 1e-4;
        for (int i = 0; i < 24; i++) {
            float turn = i * 2.39996323, far = 0.011 * c.camera.size.y * sqrt((i + 0.5) / 24);
            float2 q = uv + far * float2(cos(turn), sin(turn)) / c.camera.size;
            float w = pow(share(mask, c, q), 6);
            sum += w * to_linear(seen(luma, chroma, c.camera, q));
            total += w;
        }
        rgb = mix(sum / total, rgb, max(smoothstep(0.75, 0.98, a), 1 - saturate(total * 4)));
    }
    out.write(c.flag ? float4(rgb * a, a) : float4(mix(blurred.sample(flat, uv).rgb, rgb, a), 1), at);
}

// What is drawn over the picture: covers.
#import "compose.h"

enum { VEIL_HIDE, VEIL_LIGHT };

// Seconds of the video.
static const double VEIL_FADE = 0.2;

static float eased(double x) {
    x = fmin(fmax(x, 0), 1);
    return (float)(x * x * (3 - 2 * x));
}

id<MTLBuffer> lay_covers(Plan *plan, double src, double speed, Shot *shot, Still *screen, id<MTLCommandBuffer> work, id<MTLBuffer> *weave) {
    const Veil *veils = plan->veils.bytes;
    size_t n = plan->veils.length / sizeof *veils;
    NSMutableData *kinds[2] = { NSMutableData.new, NSMutableData.new };
    simd_float2 card = shot->card.zw;
    float brightest = 0;
    for (size_t i = 0; i < n; i++) {
        const Veil *v = &veils[i];
        // Only outside of its span does it fade, so that its first and last picture are whole.
        float alpha = eased(1 - fmax(v->a - src, src - v->b) / (VEIL_FADE * speed));
        if (alpha == 0) continue;
        simd_float2 reach = simd_make_float2(v->w, v->h) * card, middle = (simd_make_float2(v->x, v->y) * 2 + simd_make_float2(v->w, v->h) - 1) * card;
        float shorter = fminf(reach.x, reach.y), radius = fminf(0.024f * card.y, 0.5f * shorter);
        if (v->kind == VEIL_HIDE) {
            // Large enough that the corners of what was asked for are under the round ones, and that no
            // filter reaches from beside it to what is under it.
            float texel = 2 * card.y / screen->source.size.y;
            reach += 0.3f * radius + 2 * fmaxf(1, texel);
        }
        Box b = { .at = simd_make_float4(middle, reach), .radius = radius, .alpha = alpha };
        [kinds[v->kind] appendBytes:&b length:sizeof b];
        if (v->kind == VEIL_LIGHT) brightest = fmaxf(brightest, alpha);
    }
    shot->hidden = (unsigned)(kinds[VEIL_HIDE].length / sizeof(Box));
    shot->lit = (unsigned)(kinds[VEIL_LIGHT].length / sizeof(Box));
    if (shot->hidden + shot->lit == 0) return nil;

    // One that comes while another one shines does not take light from it.
    Box *lamps = kinds[VEIL_LIGHT].mutableBytes;
    for (unsigned i = 0; i < shot->lit; i++) lamps[i].alpha /= brightest;
    shot->dark = 0.42f * brightest;
    [kinds[VEIL_HIDE] appendData:kinds[VEIL_LIGHT]];
    id<MTLBuffer> boxes = [gpu() newBufferWithBytes:kinds[VEIL_HIDE].bytes length:kinds[VEIL_HIDE].length options:MTLResourceStorageModeShared];
    if (shot->hidden == 0) return boxes;

    Loom loom = { .screen = screen->source, .card = card, .hidden = shot->hidden };
    *weave = [gpu() newBufferWithLength:shot->hidden * WEAVE * WEAVE * sizeof(simd_float4) options:MTLResourceStorageModePrivate];
    id<MTLComputeCommandEncoder> c = [work computeCommandEncoder];
    [c setComputePipelineState:kernel_state(@"weave")];
    [c setBytes:&loom length:sizeof loom atIndex:0];
    [c setBuffer:boxes offset:0 atIndex:1];
    [c setBuffer:*weave offset:0 atIndex:2];
    [c setTexture:screen->plane[0] atIndex:0];
    [c setTexture:screen->plane[1] atIndex:1];
    [c dispatchThreads:MTLSizeMake(WEAVE * WEAVE, shot->hidden, 1) threadsPerThreadgroup:MTLSizeMake(WEAVE * WEAVE, 1, 1)];
    [c endEncoding];
    return boxes;
}

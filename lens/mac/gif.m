// GIF: one palette for the whole film, dithered by place so that still parts stay still, and only the
// part of each frame that changed.
#import "compose.h"

enum { COLORS = 255, CLEAR = 255, BIN = 6, SAMPLES = 24 };

typedef struct { simd_float3 sum; float weight; } Bin;

static simd_float3 to_oklab(const uint8_t *c) {
    float v[3];
    for (int i = 0; i < 3; i++) {
        float x = c[i] / 255.0f;
        v[i] = x <= 0.04045f ? x / 12.92f : powf((x + 0.055f) / 1.055f, 2.4f);
    }
    float l = cbrtf(0.4122214708f * v[0] + 0.5363325363f * v[1] + 0.0514459929f * v[2]);
    float m = cbrtf(0.2119034982f * v[0] + 0.6806995451f * v[1] + 0.1073969566f * v[2]);
    float s = cbrtf(0.0883024619f * v[0] + 0.2817188376f * v[1] + 0.6299787005f * v[2]);
    return simd_make_float3(0.2104542553f * l + 0.7936177850f * m - 0.0040720468f * s, 1.9779984951f * l - 2.4285922050f * m + 0.4505937099f * s,
                            0.0259040371f * l + 0.7827717662f * m - 0.8086757660f * s);
}

static void to_srgb(simd_float3 c, uint8_t *out) {
    float l = c.x + 0.3963377774f * c.y + 0.2158037573f * c.z, m = c.x - 0.1055613458f * c.y - 0.0638541728f * c.z, s = c.x - 0.0894841775f * c.y - 1.2914855480f * c.z;
    l *= l * l, m *= m * m, s *= s * s;
    float v[3] = { 4.0767416621f * l - 3.3077115913f * m + 0.2309699292f * s, -1.2684380046f * l + 2.6097574011f * m - 0.3413193965f * s, -0.0041960863f * l - 0.7034186147f * m + 1.7076147010f * s };
    for (int i = 0; i < 3; i++) {
        float x = simd_clamp(v[i], 0, 1);
        out[i] = (uint8_t)lroundf(255 * (x <= 0.0031308f ? x * 12.92f : 1.055f * powf(x, 1 / 2.4f) - 0.055f));
    }
}

// Splits the colours where they vary most until there are `COLORS` groups, then settles each group on
// its own middle.
static uint32_t choose(Bin *bins, uint32_t n, simd_float3 *out) {
    typedef struct { uint32_t from, to; float spread; int axis; } Group;
    Group groups[COLORS];
    void (^measure)(Group *) = ^(Group *g) {
        simd_float3 mean = 0, square = 0;
        float weight = 0;
        for (uint32_t i = g->from; i < g->to; i++) mean += bins[i].sum * bins[i].weight, weight += bins[i].weight;
        mean /= weight;
        for (uint32_t i = g->from; i < g->to; i++) square += bins[i].weight * (bins[i].sum - mean) * (bins[i].sum - mean);
        g->axis = square.x >= square.y && square.x >= square.z ? 0 : square.y >= square.z ? 1 : 2;
        g->spread = g->to - g->from > 1 ? square[g->axis] : 0;
    };
    uint32_t count = 1;
    groups[0] = (Group) { .to = n };
    measure(&groups[0]);
    while (count < COLORS) {
        uint32_t widest = 0;
        for (uint32_t i = 1; i < count; i++) if (groups[i].spread > groups[widest].spread) widest = i;
        Group *g = &groups[widest];
        if (g->spread <= 0) break;
        int axis = g->axis;
        qsort_b(bins + g->from, g->to - g->from, sizeof *bins, ^int(const void *a, const void *b) {
            float x = ((const Bin *)a)->sum[axis], y = ((const Bin *)b)->sum[axis];
            return (x > y) - (x < y);
        });
        float half = 0, sum = 0;
        for (uint32_t i = g->from; i < g->to; i++) half += bins[i].weight / 2;
        uint32_t cut = g->from;
        while (cut < g->to - 1 && sum < half) sum += bins[cut++].weight;
        cut = MAX(cut, g->from + 1);
        groups[count] = (Group) { .from = cut, .to = g->to };
        g->to = cut;
        measure(g);
        measure(&groups[count++]);
    }
    for (uint32_t k = 0; k < count; k++) {
        simd_float3 mean = 0;
        float weight = 0;
        for (uint32_t i = groups[k].from; i < groups[k].to; i++) mean += bins[i].sum * bins[i].weight, weight += bins[i].weight;
        out[k] = mean / weight;
    }
    for (int round = 0; round < 6; round++) {
        simd_float3 sum[COLORS] = {};
        float weight[COLORS] = {};
        for (uint32_t i = 0; i < n; i++) {
            uint32_t near = 0;
            float best = INFINITY;
            for (uint32_t k = 0; k < count; k++) {
                float d = simd_distance_squared(bins[i].sum, out[k]);
                if (d < best) best = d, near = k;
            }
            sum[near] += bins[i].sum * bins[i].weight;
            weight[near] += bins[i].weight;
        }
        for (uint32_t k = 0; k < count; k++) if (weight[k] > 0) out[k] = sum[k] / weight[k];
    }
    return count;
}

static id<MTLTexture> readable(MTLPixelFormat format, uint32_t w, uint32_t h) {
    MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:format width:w height:h mipmapped:NO];
    d.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite | MTLTextureUsageRenderTarget;
    d.storageMode = MTLStorageModeShared;
    return [gpu() newTextureWithDescriptor:d];
}

// The colours of moments spread over the whole film.
static bool palette(Feed *film, const Export *e, Renderer *renderer, Palette *out, _Atomic bool *stop) {
    double each = film->plan.duration / SAMPLES;
    Feed *feed = [[Feed alloc] initWithPlan:film->plan take:film->take every:each];
    id<MTLTexture> t = readable(MTLPixelFormatRGBA8Unorm, e->w, e->h);
    uint8_t *pixels = malloc(e->w * e->h * 4);
    Bin *bins = calloc(1 << 3 * BIN, sizeof *bins);
    for (int i = 0; i < SAMPLES && !*stop; i++) @autoreleasepool {
        Still *screen, *camera;
        if (![feed at:(i + 0.5) * each screen:&screen camera:&camera]) break;
        id<MTLCommandBuffer> work = [renderer->queue commandBuffer];
        [renderer draw:(i + 0.5) * each every:1.0 / e->fps plan:film->plan take:film->take screen:screen camera:camera into:t on:work];
        [work commit];
        [work waitUntilCompleted];
        [t getBytes:pixels bytesPerRow:e->w * 4 fromRegion:MTLRegionMake2D(0, 0, e->w, e->h) mipmapLevel:0];
        for (size_t p = 0; p < (size_t)e->w * e->h; p += 3) {
            const uint8_t *c = pixels + 4 * p;
            Bin *b = &bins[c[0] >> (8 - BIN) << 2 * BIN | c[1] >> (8 - BIN) << BIN | c[2] >> (8 - BIN)];
            b->sum += simd_make_float3(c[0], c[1], c[2]);
            b->weight++;
        }
    }
    [feed stop];
    free(pixels);
    uint32_t n = 0;
    for (uint32_t i = 0; i < 1 << 3 * BIN; i++) {
        if (bins[i].weight == 0) continue;
        simd_float3 mean = bins[i].sum / bins[i].weight;
        // A root, so that a small button in its own colour is not outvoted by the backdrop.
        bins[n++] = (Bin) { to_oklab((uint8_t[]) { lroundf(mean.x), lroundf(mean.y), lroundf(mean.z) }), sqrtf(bins[i].weight) };
    }
    simd_float3 colors[COLORS];
    if (n > 0) out->count = choose(bins, n, colors);
    for (uint32_t i = 0; i < out->count; i++) out->rgb[i] = simd_make_float4(colors[i], 0);
    free(bins);
    return n > 0;
}

// Variable-length codes packed into blocks of 255 bytes.
typedef struct {
    FILE *file;
    uint32_t bits, held;
    uint8_t block[256];
} Packer;

static void put(Packer *p, uint32_t code, uint32_t size) {
    p->bits |= code << p->held;
    p->held += size;
    while (p->held >= 8) {
        p->block[++p->block[0]] = (uint8_t)p->bits;
        p->bits >>= 8;
        p->held -= 8;
        if (p->block[0] == 255) {
            fwrite(p->block, 1, 256, p->file);
            p->block[0] = 0;
        }
    }
}

static void lzw(FILE *file, const uint8_t *at, uint32_t w, uint32_t h, uint32_t stride) {
    enum { START = 256, END = 257, FULL = 4096, SLOTS = 1 << 14 };
    static _Thread_local uint32_t table[SLOTS];     // Prefix code and byte in the high bits, code in the low 12.
    memset(table, 0xff, sizeof table);
    Packer p = { .file = file };
    fputc(8, file);
    put(&p, START, 9);
    uint32_t next = END + 1, size = 9, prefix = at[0];
    for (size_t i = 1; i < (size_t)w * h; i++) {
        uint8_t c = at[i / w * stride + i % w];
        uint32_t key = prefix << 8 | c, slot = (key * 2654435761u) >> 18;
        while (table[slot] != UINT32_MAX && table[slot] >> 12 != key) slot = (slot + 1) & (SLOTS - 1);
        if (table[slot] != UINT32_MAX) {
            prefix = table[slot] & 0xfff;
            continue;
        }
        put(&p, prefix, size);
        if (next < FULL) {
            table[slot] = key << 12 | next;
            if (next++ == 1u << size) size++;
        } else {
            put(&p, START, size);
            memset(table, 0xff, sizeof table);
            next = END + 1, size = 9;
        }
        prefix = c;
    }
    put(&p, prefix, size);
    put(&p, END, size);
    if (p.held) put(&p, 0, 8 - p.held);
    if (p.block[0]) fwrite(p.block, 1, p.block[0] + 1u, file);
    fputc(0, file);
}

static void put16(FILE *f, uint32_t v) { fputc(v & 255, f), fputc(v >> 8 & 255, f); }

bool write_gif(Feed *feed, const Export *e, FILE *file, _Atomic float *progress, _Atomic bool *stop) {
    enum { SLOTS = 3 };
    uint32_t w = e->w, h = e->h;
    size_t area = (size_t)w * h;
    Renderer *renderer = [Renderer new];
    Palette colors = {};
    if (!palette(feed, e, renderer, &colors, stop) || *stop) return false;

    fwrite("GIF89a", 1, 6, file);
    put16(file, w), put16(file, h);
    fwrite((uint8_t[]) { 0xf7, 0, 0 }, 1, 3, file);
    uint8_t table[768] = {};
    for (uint32_t i = 0; i < colors.count; i++) to_srgb(colors.rgb[i].xyz, table + 3 * i);
    fwrite(table, 1, sizeof table, file);
    fwrite("\x21\xff\x0bNETSCAPE2.0\x03\x01\0\0\0", 1, 19, file);

    id<MTLComputePipelineState> index = kernel_state(@"index");
    id<MTLBuffer> given = [gpu() newBufferWithBytes:&colors length:sizeof colors options:MTLResourceStorageModeShared];
    id<MTLTexture> canvas = readable(MTLPixelFormatRGBA8Unorm, w, h), out[SLOTS];
    id<MTLCommandBuffer> work[SLOTS];
    for (int i = 0; i < SLOTS; i++) out[i] = readable(MTLPixelFormatR8Uint, w, h);

    // What the viewer shows, the frame just made, and the change waiting to learn how long it stays.
    uint8_t *on = malloc(3 * area), *fresh = on + area, *change = fresh + area;
    MTLRegion wait = {};
    int64_t since = 0, frames = llround(feed->plan.duration * e->fps), begun = 0;
    bool ok = true;
    for (int64_t i = 0; i <= frames && ok && !*stop; i++) @autoreleasepool {
        while (begun < frames && begun < i + SLOTS) {
            Still *screen, *camera;
            double t = (double)begun / e->fps;
            if (![feed at:t screen:&screen camera:&camera]) { ok = false; break; }
            id<MTLCommandBuffer> b = work[begun % SLOTS] = [renderer->queue commandBuffer];
            [renderer draw:t every:1.0 / e->fps plan:feed->plan take:feed->take screen:screen camera:camera into:canvas on:b];
            id<MTLComputeCommandEncoder> c = [b computeCommandEncoder];
            [c setComputePipelineState:index];
            [c setBuffer:given offset:0 atIndex:0];
            [c setTexture:canvas atIndex:0];
            [c setTexture:out[begun % SLOTS] atIndex:1];
            [c dispatchThreads:MTLSizeMake(w, h, 1) threadsPerThreadgroup:MTLSizeMake(32, 16, 1)];
            [c endEncoding];
            [b commit];
            begun++;
        }
        MTLRegion box = {};
        if (ok && i < frames) {
            [work[i % SLOTS] waitUntilCompleted];
            [out[i % SLOTS] getBytes:fresh bytesPerRow:w fromRegion:MTLRegionMake2D(0, 0, w, h) mipmapLevel:0];
            size_t left = w, right = 0, top = h, bottom = 0;
            for (size_t y = 0; y < h; y++) {
                const uint8_t *a = on + y * w, *b = fresh + y * w;
                if (i > 0 && !memcmp(a, b, w)) continue;
                size_t l = 0, r = w;
                if (i > 0) { while (a[l] == b[l]) l++; while (a[r - 1] == b[r - 1]) r--; }
                left = MIN(left, l), right = MAX(right, r), top = MIN(top, y), bottom = y + 1;
            }
            if (bottom == 0) continue;
            box = MTLRegionMake2D(left, top, right - left, bottom - top);
        }
        if (i > 0) {
            uint32_t hundredths = (uint32_t)(llround(100.0 * i / e->fps) - llround(100.0 * since / e->fps));
            fwrite((uint8_t[]) { 0x21, 0xf9, 4, 1 << 2 | 1 }, 1, 4, file);
            put16(file, hundredths);
            fwrite((uint8_t[]) { CLEAR, 0, 0x2c }, 1, 3, file);
            put16(file, (uint32_t)wait.origin.x), put16(file, (uint32_t)wait.origin.y), put16(file, (uint32_t)wait.size.width), put16(file, (uint32_t)wait.size.height);
            fputc(0, file);
            lzw(file, change + wait.origin.y * w + wait.origin.x, (uint32_t)wait.size.width, (uint32_t)wait.size.height, w);
            ok = !ferror(file);
        }
        if (i == frames) break;
        for (size_t p = 0; p < area; p++) change[p] = i > 0 && on[p] == fresh[p] ? CLEAR : fresh[p];
        memcpy(on, fresh, area);
        wait = box, since = i;
        *progress = (float)i / frames;
    }
    free(on);
    fputc(0x3b, file);
    return ok && !*stop && !ferror(file);
}

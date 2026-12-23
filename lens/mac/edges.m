// Long straight lines in the recorded picture: where a window, a toolbar or a side bar begins. Found in the
// background, for the editor to snap to.
#import "compose.h"

// Of 255. Less is a gradient, or what compression leaves.
enum { STEP = 3 };
// Pixels a line may be missing before it ends counts for this many that were there.
enum { FORGIVE = 8 };
// Lines this close together are the two sides of one.
enum { APART = 3 };

// The light of the picture, one byte a pixel, with rows of `*w` bytes.
static uint8_t *light(CVPixelBufferRef b, size_t *w, size_t *h) {
    *w = CVPixelBufferGetWidth(b), *h = CVPixelBufferGetHeight(b);
    uint8_t *out = malloc(*w * *h);
    CVPixelBufferLockBaseAddress(b, kCVPixelBufferLock_ReadOnly);
    bool planar = CVPixelBufferIsPlanar(b);
    const uint8_t *from = planar ? CVPixelBufferGetBaseAddressOfPlane(b, 0) : CVPixelBufferGetBaseAddress(b);
    size_t row = planar ? CVPixelBufferGetBytesPerRowOfPlane(b, 0) : CVPixelBufferGetBytesPerRow(b);
    OSType type = CVPixelBufferGetPixelFormatType(b);
    // The upper byte of two, green of four, or all there is.
    size_t each = !planar ? 4 : type == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange || type == kCVPixelFormatType_420YpCbCr10BiPlanarFullRange ? 2 : 1;
    for (size_t y = 0; y < *h; y++) {
        const uint8_t *p = from + y * row + (each > 1);
        uint8_t *to = out + y * *w;
        if (each == 1) memcpy(to, p, *w);
        else for (size_t x = 0; x < *w; x++) to[x] = p[x * each];
    }
    CVPixelBufferUnlockBaseAddress(b, kCVPixelBufferLock_ReadOnly);
    return out;
}

// A run of `most` pixels that ended before `end`, as an edge on a side of `size` pixels.
static Edge edge_of(size_t at, size_t across, int most, size_t end, size_t size, bool upright) {
    return (Edge) { (float)at / across, (float)(end > (size_t)most ? end - most : 0) / size, (float)end / size, upright };
}

static NSData *edges_in(CVPixelBufferRef b) {
    size_t w, h;
    uint8_t *g = light(b, &w, &h);
    NSMutableData *found = [NSMutableData data];
    int tall = MAX((int)h / 5, 32), wide = MAX((int)w / 5, 32);

    int16_t *run = calloc(w, sizeof *run), *most = calloc(w, sizeof *most), *end = calloc(w, sizeof *end);
    for (size_t y = 0; y < h; y++) {
        const uint8_t *p = g + y * w;
        for (size_t x = 1; x < w; x++) {
            int16_t now = abs(p[x] - p[x - 1]) > STEP ? run[x] + 1 : MAX(run[x] - FORGIVE, 0);
            run[x] = now;
            end[x] = now > most[x] ? (int16_t)(y + 1) : end[x];
            most[x] = MAX(most[x], now);
        }
    }
    for (size_t x = 1; x < w; x++) if (most[x] >= tall) {
        Edge e = edge_of(x, w, most[x], end[x], h, true);
        [found appendBytes:&e length:sizeof e];
    }
    free(run), free(most), free(end);

    for (size_t y = 1; y < h; y++) {
        const uint8_t *p = g + y * w, *q = p - w;
        int any = 0;
        for (size_t x = 0; x < w; x++) any += abs(p[x] - q[x]) > STEP;
        if (any < wide) continue;
        int now = 0, best = 0;
        size_t stop = 0;
        for (size_t x = 0; x < w; x++) {
            now = abs(p[x] - q[x]) > STEP ? now + 1 : MAX(now - FORGIVE, 0);
            if (now > best) best = now, stop = x + 1;
        }
        if (best < wide) continue;
        Edge e = edge_of(y, h, best, stop, w, false);
        [found appendBytes:&e length:sizeof e];
    }
    free(g);

    // The longest first, and of lines right beside each other only that one.
    qsort_b(found.mutableBytes, found.length / sizeof(Edge), sizeof(Edge), ^int(const void *a, const void *b) {
        float p = ((const Edge *)a)->to - ((const Edge *)a)->from, q = ((const Edge *)b)->to - ((const Edge *)b)->from;
        return (p < q) - (p > q);
    });
    NSMutableData *out = [NSMutableData data];
    const Edge *all = found.bytes;
    for (size_t i = 0; i < found.length / sizeof(Edge); i++) {
        const Edge *kept = out.bytes;
        size_t n = out.length / sizeof(Edge);
        bool twin = false;
        for (size_t k = 0; k < n; k++) twin |= kept[k].upright == all[i].upright && fabsf(kept[k].at - all[i].at) * (all[i].upright ? w : h) <= APART;
        if (!twin) [out appendBytes:&all[i] length:sizeof(Edge)];
    }
    return out;
}

@interface Edges : NSObject {
@public
    Still *of;
}
@property (atomic) NSData *found;
@end
@implementation Edges
@end

static Edges *edges;

size_t lens_edges(Edge *out, size_t cap) {
    Still *p = shown_screen();
    if (!p || !p->buffer) return 0;
    // One search at a time, however fast the playhead moves.
    if (!edges || (edges->of != p && edges.found)) {
        Edges *e = edges = [Edges new];
        e->of = p;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ e.found = edges_in(p->buffer); });
    }
    NSData *all = edges->of == p ? edges.found : nil;
    size_t n = MIN(all.length / sizeof(Edge), cap);
    memcpy(out, all.bytes, n * sizeof(Edge));
    return n;
}

void stop_edges(void) { edges = nil; }

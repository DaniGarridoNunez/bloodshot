// Small pictures of a take, and its loudness, made in the background.
#import "compose.h"
#import <objc/runtime.h>
#include <os/lock.h>

@interface Strip : NSObject {
@public
    uint32_t n, w, h;
    _Atomic bool stop, over; // `over` once it has made all it could
    os_unfair_lock lock;
    NSMutableDictionary<NSNumber *, NSData *> *ready;
}
@end

Plan *bare_plan(double src, Film *film, float aspect) {
    Frame frame = { .src = src, .zoom = 1, .cx = 0.5, .cy = 0.5, .ring_t = 1 };
    float have = film->size.x / film->size.y, x = fmaxf(have / aspect, 1), y = fmaxf(aspect / have, 1);
    Plan *plan = [Plan new];
    plan->frames = [NSData dataWithBytes:&frame length:sizeof frame];
    plan->fps = 1;
    plan->style = (Style) { .card = { (1 - x) / 2, (1 - y) / 2, x, y }, .crop = { 0, 0, 1, 1 }, .aspect = aspect };
    return plan;
}

@implementation Strip

- (void)add:(uint32_t)i from:(Still *)p camera:(Still *)camera with:(Renderer *)r plan:(Plan *)plan take:(Take *)take {
    MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:w height:h mipmapped:NO];
    d.usage = MTLTextureUsageRenderTarget;
    d.storageMode = MTLStorageModeShared;
    id<MTLTexture> t = [gpu() newTextureWithDescriptor:d];
    id<MTLCommandBuffer> work = [r->queue commandBuffer];
    [r draw:0 every:1 plan:plan take:take screen:p camera:camera into:t on:work];
    [work commit];
    [work waitUntilCompleted];
    NSMutableData *pixels = [NSMutableData dataWithLength:w * h * 4];
    [t getBytes:pixels.mutableBytes bytesPerRow:w * 4 fromRegion:MTLRegionMake2D(0, 0, w, h) mipmapLevel:0];
    os_unfair_lock_lock(&lock);
    ready[@(i)] = pixels;
    os_unfair_lock_unlock(&lock);
}

- (void)run:(Take *)take {
    Film *film = take->screen;
    Plan *plan = bare_plan(0, film, (float)w / h);

    // The nearest key frame first, which costs one picture to decode, spread over the strip so that it
    // fills in evenly. Then the exact one, front to back.
    uint32_t *exact = calloc(2 * n, sizeof *exact), *rough = exact + n;
    uint32_t span = 1;
    while (span < n) span *= 2;
    for (uint32_t i = 0; i < n; i++) {
        exact[i] = [film at:(i + 0.5) * film->duration / n];
        rough[i] = film->samples[film->samples[film->order[exact[i]]].key].shown;
    }
    Renderer *renderer = [Renderer new];
    Lane *lane = [[Lane alloc] initWithFilm:film];
    for (uint32_t step = span; step > 0 && !stop; step /= 2) {
        for (uint32_t i = step == span ? 0 : step; i < n && !stop; i += step == span ? span : 2 * step) @autoreleasepool {
            [lane want:&rough[i] count:1];
            Still *p = [lane wait:rough[i]];
            if (p) [self add:i from:p camera:nil with:renderer plan:plan take:take];
        }
    }
    for (uint32_t i = 0; i < n && !stop; i++) @autoreleasepool {
        if (exact[i] == rough[i]) continue;
        [lane want:&exact[i] count:MIN(n - i, 2u)];
        Still *p = [lane wait:exact[i]];
        if (p) [self add:i from:p camera:nil with:renderer plan:plan take:take];
    }
    [lane stop];
    free(exact);
}

- (int32_t)take:(uint8_t *)rgba cap:(size_t)cap {
    bool ended = over;
    os_unfair_lock_lock(&lock);
    NSNumber *i = ready.keyEnumerator.nextObject;
    NSData *pixels = i ? ready[i] : nil;
    if (i) [ready removeObjectForKey:i];
    os_unfair_lock_unlock(&lock);
    if (!i) return ended ? NO_MORE : NOT_YET;
    memcpy(rgba, pixels.bytes, MIN(cap, pixels.length));
    return i.intValue;
}

// The camera where `frame` has it, filling the picture, once in each of `styles`.
- (void)run:(Take *)take frame:(Frame)frame styles:(NSData *)styles {
    Lane *lane = [[Lane alloc] initWithFilm:take->camera];
    uint32_t at = [take->camera at:frame.src - take->cam_start];
    [lane want:&at count:1];
    Still *p = [lane wait:at];
    Renderer *renderer = [Renderer new];
    frame = (Frame) { .src = frame.src, .zoom = 1, .cx = 0.5, .cy = 0.5, .ring_t = 1, .cam_x = 0.5, .cam_y = 0.5, .cam_w = 1, .cam_h = 1, .cam_alpha = 1, .cam_dx = frame.cam_dx, .cam_dy = frame.cam_dy };
    for (uint32_t i = 0; p && i < styles.length / sizeof(Style) && !stop; i++) {
        Plan *plan = [Plan new];
        plan->frames = [NSData dataWithBytes:&frame length:sizeof frame];
        plan->fps = 1;
        plan->style = ((const Style *)styles.bytes)[i];
        plan->style.bg_kind = BG_COLOR;
        plan->style.cam_back = CAM_KEEP;
        [self add:i from:p camera:p with:renderer plan:plan take:take];
    }
    [lane stop];
}

@end

static Strip *strip, *portraits;

void lens_strip(uint32_t n, uint32_t w, uint32_t h) {
    if (strip) strip->stop = true;
    Strip *s = strip = [Strip new];
    s->n = n, s->w = w, s->h = h;
    s->ready = [NSMutableDictionary dictionary];
    Opening *o = opening;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        dispatch_sync(loading(), ^{});
        if (o.take) [s run:o.take];
        s->over = true;
    });
}

int32_t lens_strip_take(uint8_t *rgba, size_t cap) {
    return strip ? [strip take:rgba cap:cap] : NO_MORE;
}

void lens_portraits(double at, const Style *styles, size_t n, uint32_t w, uint32_t h) {
    if (portraits) portraits->stop = true;
    portraits = nil;
    Take *take = open_take();
    if (!take || !take->camera || open_plan.count == 0) return;
    Strip *s = portraits = [Strip new];
    s->w = w, s->h = h;
    s->ready = [NSMutableDictionary dictionary];
    Frame frame = ((const Frame *)open_plan->frames.bytes)[[open_plan at:at]];
    NSData *list = [NSData dataWithBytes:styles length:n * sizeof *styles];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ [s run:take frame:frame styles:list]; s->over = true; });
}

int32_t lens_portrait_take(uint8_t *rgba, size_t cap) { return portraits ? [portraits take:rgba cap:cap] : NO_MORE; }

void stop_strip(void) {
    if (strip) strip->stop = true;
    if (portraits) portraits->stop = true;
    strip = portraits = nil;
}

enum { PEAKS = 100, RATE = 16000 };

@interface Wave ()
@property (atomic) NSData *peaks;
@end

@implementation Wave {
    dispatch_group_t work;
}

+ (instancetype)of:(AVAssetTrack *)track in:(Take *)take {
    static char key;
    @synchronized (track) {
        Wave *w = objc_getAssociatedObject(track, &key);
        if (w) return w;
        w = [Wave new];
        objc_setAssociatedObject(track, &key, w, OBJC_ASSOCIATION_RETAIN);
        w->work = dispatch_group_create();
        dispatch_group_async(w->work, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ [w listenTo:track in:take]; });
        return w;
    }
}

- (void)wait:(_Atomic bool *)stop {
    while (dispatch_group_wait(work, dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_MSEC)) && !*stop) {}
}

- (void)listenTo:(AVAssetTrack *)track in:(Take *)take {
    size_t n = (size_t)ceil((take ? take->screen->duration : CMTimeGetSeconds(CMTimeRangeGetEnd(track.timeRange))) * PEAKS) + 1;
    NSMutableData *out = [NSMutableData dataWithLength:n * sizeof(float)], *squares = [NSMutableData dataWithLength:n * sizeof(float)];
    float *peak = out.mutableBytes, *square = squares.mutableBytes;
    AVAssetReader *reader = [AVAssetReader assetReaderWithAsset:track.asset error:NULL];
    NSDictionary *pcm = @{ AVFormatIDKey: @(kAudioFormatLinearPCM), AVSampleRateKey: @(RATE), AVNumberOfChannelsKey: @1, AVLinearPCMBitDepthKey: @32, AVLinearPCMIsFloatKey: @YES, AVLinearPCMIsBigEndianKey: @NO, AVLinearPCMIsNonInterleaved: @NO };
    AVAssetReaderTrackOutput *from = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:track outputSettings:pcm];
    from.alwaysCopiesSampleData = NO;
    [reader addOutput:from];
    [reader startReading];
    CMSampleBufferRef s;
    NSMutableData *samples = [NSMutableData data];
    while ((s = [from copyNextSampleBuffer])) {
        double at = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(s));
        CMBlockBufferRef bytes = CMSampleBufferGetDataBuffer(s);
        size_t size = bytes ? CMBlockBufferGetDataLength(bytes) : 0, count = size / sizeof(float), i = 0;
        if (samples.length < size) samples.length = size;
        float *v = samples.mutableBytes;
        if (CMBlockBufferCopyDataBytes(bytes, 0, size, v)) count = 0;
        while (i < count) {
            // To the end of the peak this sample falls in.
            size_t slot = (size_t)fmax((at + (double)i / RATE) * PEAKS + 1e-6, 0);
            size_t run = (size_t)fmax(ceil(((slot + 1.0) / PEAKS - at) * RATE - i), 1), k = MIN(run, count - i);
            float top, sum;
            vDSP_maxmgv(v + i, 1, &top, k);
            vDSP_svesq(v + i, 1, &sum, k);
            if (slot < n) peak[slot] = fmaxf(peak[slot], fminf(top, 1)), square[slot] += sum * PEAKS / RATE;
            i += run;
        }
        CFRelease(s);
    }
    [self tell:peak squares:square count:n];
    self.peaks = out;
}

// Finds the words, as `reel.tighten` does: the room and the voice are both told from the take itself, a word
// gets half the way from one to the other in decibels, and lasts until it is back near the room.
- (void)tell:(const float *)peak squares:(const float *)square count:(size_t)n {
    float *ranked = malloc(n * sizeof *ranked);
    memcpy(ranked, peak, n * sizeof *ranked);
    vDSP_vsort(ranked, n, 1);
    // A hundredth of full scale is the softest a voice gets, and a hum rises less than threefold.
    const double softest = 0.01, hum = 3.2, word = 0.1;
    double room = fmax(ranked[n / 10], 1e-4), way = fmax(ranked[n - 1 - MIN((size_t)PEAKS, n - 1)] / room, hum);
    float clear = fmax(room * sqrt(way), softest), over = room * pow(way, 0.3), top = 0;
    free(ranked);
    NSMutableData *words = [NSMutableData data];
    double sum = 0;
    size_t heard = 0;
    for (size_t i = 0, start = 0; i <= n; i++) {
        if (i < n && peak[i] > over) {
            top = fmaxf(top, peak[i]);
            continue;
        }
        if (top > clear && i - start >= word * PEAKS) {
            [words appendBytes:&(Spell) { (double)start / PEAKS, (double)i / PEAKS } length:sizeof(Spell)];
            for (size_t k = start; k < i; k++) sum += square[k];
            heard += i - start;
        }
        start = i + 1, top = 0;
    }
    _spoken = words;
    // One channel plays from both speakers.
    _voice = heard ? lufs(2 * sum / heard) : -INFINITY;
}

@end

bool lens_wave(uint32_t track, float *out, size_t n) {
    Take *t = open_take();
    if (!t || track > TRACK_MIC) return false;
    AVAssetTrack *from = track_for(open_plan, t, track);
    if (!from) {
        vDSP_vclr(out, 1, n);
        return true;
    }
    NSData *all = [Wave of:from in:t].peaks;
    if (!all) return false;
    const float *peak = all.bytes;
    double each = (all.length / sizeof *peak - 1.0) / n;
    for (size_t i = 0; i < n; i++) {
        size_t a = (size_t)(i * each), b = (size_t)ceil((i + 1) * each);
        float top;
        vDSP_maxv(peak + a, 1, &top, b - a);
        // Ears hear loudness closer to a root than to the amplitude itself.
        out[i] = sqrtf(top);
    }
    return true;
}

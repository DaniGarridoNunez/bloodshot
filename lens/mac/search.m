// Reads the text on the screen of a recording and finds the faces, for `reel.hide_secrets` to judge. It goes through
// the film once, compares each picture with what was read last, and reads the rows that changed.
#import "compose.h"
#import <Accelerate/Accelerate.h>
#import <Vision/Vision.h>
#include <wchar.h>

// Seconds between two looks while something changes. Text that is gone sooner is not found.
static const double EVERY = 0.1;

@interface Search : NSObject {
@public
    NSString *folder;
    _Atomic uint32_t phase;
    _Atomic float progress;
    _Atomic bool stop;
    NSMutableData *glances, *rows, *letters, *ends; // Whole once `phase` is DONE.
}
@end

@implementation Search {
    vImage_Buffer known; // The luma that was read last.
    NSMutableDictionary<NSString *, NSNumber *> *places;
    VNRecognizeTextRequest *read;
    Crowd *crowd;
}

- (instancetype)initIn:(NSString *)f {
    self = [super init];
    folder = f;
    phase = WORKING;
    glances = NSMutableData.new, rows = NSMutableData.new, letters = NSMutableData.new, ends = NSMutableData.new;
    places = NSMutableDictionary.new;
    read = VNRecognizeTextRequest.new;
    // The accurate reader wants the neural engine, whatever device it is given. This one never does, and
    // reads a screen in a tenth of a second.
    read.recognitionLevel = VNRequestTextRecognitionLevelFast;
    // It would turn a key into words.
    read.usesLanguageCorrection = NO;
    crowd = Crowd.new;
    return self;
}

- (void)dealloc { free(known.data); }

static unsigned char plain(unichar c) {
    if (c < 128) return c;
    if (wcschr(L"•●∙◦·", c)) return '*';
    if (wcschr(L"©®", c)) return '@';
    if (wcschr(L"–—−", c)) return '-';
    NSString *s = [[NSString stringWithCharacters:&c length:1] stringByFoldingWithOptions:NSDiacriticInsensitiveSearch locale:nil];
    return [s characterAtIndex:0] < 128 ? [s characterAtIndex:0] : '?';
}

// Where the characters of `t` are kept. The same text is kept once.
- (uint32_t)keep:(VNRecognizedText *)t in:(CGRect)box {
    NSString *s = t.string;
    NSNumber *place = places[s];
    if (place) return place.unsignedIntValue;
    uint32_t from = (uint32_t)letters.length;
    NSUInteger n = s.length;
    float end[n];
    for (NSUInteger i = 0; i < n; i++) {
        unsigned char c = plain([s characterAtIndex:i]);
        [letters appendBytes:&c length:1];
        end[i] = i ? end[i - 1] : 0;
    }
    // Asking for the box of each letter takes as long as reading them, so short words share theirs out.
    for (NSUInteger a = 0, b; a < n; a = b + 1) {
        NSRange space = [s rangeOfString:@" " options:0 range:NSMakeRange(a, n - a)];
        b = space.length ? space.location : n;
        NSUInteger step = b - a > 12 ? 1 : b - a;
        for (NSUInteger i = a; i < b; i += step) {
            CGRect w = [t boundingBoxForRange:NSMakeRange(i, step) error:NULL].boundingBox;
            float x0 = (w.origin.x - box.origin.x) / box.size.width, x1 = (CGRectGetMaxX(w) - box.origin.x) / box.size.width;
            for (NSUInteger k = 0; k < step; k++) end[i + k] = x0 + (x1 - x0) * (k + 1) / step;
            // A space ends where the next word begins.
            if (i == a && a > 0) end[a - 1] = x0;
        }
    }
    [ends appendBytes:end length:n * sizeof *end];
    places[s] = @(from);
    return from;
}

// Reads the bands `from` to `to`, which changed between `a` and `t`.
- (bool)look:(size_t)from to:(size_t)to since:(double)a at:(double)t error:(NSError **)error {
    size_t w = known.width, h = known.height;
    // With room for the lines that are cut by its edges.
    size_t top = from > 3 ? (from - 3) * BAND : 0, bottom = MIN(h, (to + 3) * BAND);
    vImage_Buffer part = { (uint8_t *)known.data + top * known.rowBytes, bottom - top, w, known.rowBytes }, large = {};
    // Its letters are too small to read. Twice the size they are not.
    if (w < FINE) {
        vImageBuffer_Init(&large, part.height * 2, w * 2, 8, kvImageNoFlags);
        vImageScale_Planar8(&part, &large, NULL, kvImageNoFlags);
        part = large;
    }
    CVPixelBufferRef picture;
    CVPixelBufferCreateWithBytes(NULL, part.width, part.height, kCVPixelFormatType_OneComponent8, part.data, part.rowBytes, NULL, NULL, NULL, &picture);
    bool ok = [[[VNImageRequestHandler alloc] initWithCVPixelBuffer:picture options:@{}] performRequests:@[ read ] error:error];
    CVPixelBufferRelease(picture);
    free(large.data);
    if (!ok) return false;

    Glance g = { .a = a, .t = t, .first = (uint32_t)(rows.length / sizeof(Row)), .n = (uint32_t)read.results.count,
                 .top = (from ? from - 1 : 0) * BAND / (float)h, .bottom = MIN(h, (to + 1) * BAND) / (float)h };
    for (VNRecognizedTextObservation *line in read.results) {
        VNRecognizedText *text = [line topCandidates:1][0];
        CGRect b = line.boundingBox;
        float high = (bottom - top) / (float)h;
        Row r = { .x = b.origin.x, .w = b.size.width, .y = top / (float)h + (1 - CGRectGetMaxY(b)) * high, .h = b.size.height * high,
                  .from = [self keep:text in:b], .len = (uint32_t)text.string.length };
        [rows appendBytes:&r length:sizeof r];
    }
    [glances appendBytes:&g length:sizeof g];
    return true;
}

// Puts each of the `faces` in a picture to the lines that were read in the same rows, which are those of the glances
// from `g` on.
- (void)add:(NSData *)faces from:(size_t)g {
    const Row *f = faces.bytes;
    for (uint32_t more = 0; g < glances.length / sizeof(Glance); g++) {
        Glance *look = (Glance *)glances.mutableBytes + g;
        look->first += more;
        for (size_t i = 0; i < faces.length / sizeof *f; i++) {
            float middle = f[i].y + f[i].h / 2;
            // Where one went may be told with the rows that it left or with those that it came to.
            if (f[i].from != WENT && (middle < look->top || middle > look->bottom)) continue;
            [rows replaceBytesInRange:NSMakeRange((look->first + look->n) * sizeof *f, 0) withBytes:&f[i] length:sizeof *f];
            look->n++, more++;
        }
    }
}

// Which bands of `now` are not what was read last.
- (bool)compare:(CVPixelBufferRef)now into:(bool *)changed {
    const uint8_t *y = CVPixelBufferGetBaseAddressOfPlane(now, 0);
    size_t row = CVPixelBufferGetBytesPerRowOfPlane(now, 0), w = known.width, h = known.height;
    bool any = false;
    for (size_t band = 0; band * BAND < h; band++) {
        uint32_t off = 0;
        for (size_t j = band * BAND; j < MIN(h, (band + 1) * BAND); j++) {
            const uint8_t *restrict p = y + j * row, *restrict q = (uint8_t *)known.data + j * known.rowBytes;
            uint32_t n = 0;
            // The encoder makes smaller differences than this, letters that can be read larger ones.
            for (size_t i = 0; i < w; i++) n += (uint8_t)(p[i] > q[i] ? p[i] - q[i] : q[i] - p[i]) > 24;
            off += n;
        }
        changed[band] = off > 3;
        any = any || changed[band];
    }
    return any;
}

// Returns why it failed, or nil when it was done or stopped.
- (NSError *)run {
    AVURLAsset *asset = [AVURLAsset assetWithURL:[NSURL fileURLWithPath:[folder stringByAppendingPathComponent:@"screen.mov"]]];
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    __block AVAssetTrack *track;
    // Holds what goes wrong inside the pool of a picture beyond it.
    __block NSError *error;
    [asset loadTracksWithMediaType:AVMediaTypeVideo completionHandler:^(NSArray<AVAssetTrack *> *found, NSError *e) {
        track = found.firstObject;
        if (!track) error = [NSError errorWithDomain:AVFoundationErrorDomain code:AVErrorNoSourceTrack userInfo:@{ NSLocalizedDescriptionKey: @"Its video cannot be read." }];
        dispatch_semaphore_signal(done);
    }];
    dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
    AVAssetReader *reader = track ? [AVAssetReader assetReaderWithAsset:asset error:&error] : nil;
    if (!reader) return error;
    AVAssetReaderTrackOutput *film = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:track outputSettings:@{ (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_420YpCbCr8BiPlanarFullRange) }];
    film.alwaysCopiesSampleData = NO;
    [reader addOutput:film];
    [reader startReading];
    double length = CMTimeGetSeconds(CMTimeRangeGetEnd(track.timeRange)), last = -1, since = -1;
    bool ok = true, *changed = NULL;
    CMSampleBufferRef s = [film copyNextSampleBuffer], next;
    for (; s && ok && !stop; s = next) @autoreleasepool {
        next = [film copyNextSampleBuffer];
        CVPixelBufferRef now = CMSampleBufferGetImageBuffer(s);
        double t = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(s));
        double until = next ? CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(next)) : INFINITY;
        if (now) {
            CVPixelBufferLockBaseAddress(now, kCVPixelBufferLock_ReadOnly);
            if (!known.data) {
                vImageBuffer_Init(&known, CVPixelBufferGetHeight(now), CVPixelBufferGetWidth(now), 8, kvImageNoFlags);
                memset(known.data, 128, known.height * known.rowBytes);
                changed = calloc(known.height / BAND + 2, 1);
            }
            size_t bands = (known.height + BAND - 1) / BAND;
            if (![self compare:now into:changed]) since = -1;
            else if (since < 0) since = t;
            if (since >= 0 && until - last >= EVERY) {
                // Letters are read on the CPU, faces are found on the GPU.
                dispatch_group_t both = dispatch_group_create();
                __block NSData *faces;
                __block NSError *wrong;
                double began = since;
                dispatch_group_async(both, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
                    @autoreleasepool {
                        NSError *e;
                        faces = [crowd look:now in:changed since:began error:&e];
                        wrong = e;
                    }
                });
                size_t looked = glances.length / sizeof(Glance);
                for (size_t from = 0, to; ok && from < bands; from = to) {
                    for (to = from; to < bands && !changed[to]; to++) {}
                    from = to;
                    // Changes less than two lines apart are read together.
                    for (size_t still = 0; to < bands && still < 5; to++) still = changed[to] ? 0 : still + 1;
                    while (to > from && !changed[to - 1]) to--;
                    if (to == from) break;
                    const uint8_t *y = CVPixelBufferGetBaseAddressOfPlane(now, 0);
                    for (size_t j = from * BAND; j < MIN(known.height, to * BAND); j++)
                        memcpy((uint8_t *)known.data + j * known.rowBytes, y + j * CVPixelBufferGetBytesPerRowOfPlane(now, 0), known.width);
                    ok = [self look:from to:to since:since at:t error:&error];
                }
                dispatch_group_wait(both, DISPATCH_TIME_FOREVER);
                if (faces) [self add:faces from:looked];
                else if (ok) ok = false, error = wrong;
                last = t;
                since = -1;
            }
            CVPixelBufferUnlockBaseAddress(now, kCVPixelBufferLock_ReadOnly);
        }
        CFRelease(s);
        progress = fmin(t / length, 1);
    }
    if (s) CFRelease(s);
    free(changed);
    return ok ? reader.error : error;
}

@end

static Search *search;

void lens_search(Bytes dir, size_t n) {
    lens_search_stop();
    Search *s = search = [[Search alloc] initIn:text(dir, n)];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSError *error = [s run];
        if (s->stop) return;
        if (error) lens_fail([NSString stringWithFormat:@"“%@” could not be searched. %@", s->folder.lastPathComponent, error.localizedDescription].UTF8String);
        s->phase = error ? FAILED : DONE;
    });
}

void lens_search_stop(void) {
    if (search) search->stop = true;
    search = nil;
}

void lens_searched(Found *out) {
    *out = (Found){};
    if (!search) return;
    out->phase = search->phase;
    out->progress = out->phase == DONE ? 1 : search->progress;
    if (out->phase != DONE) return;
    out->glances = (uint32_t)(search->glances.length / sizeof(Glance));
    out->rows = (uint32_t)(search->rows.length / sizeof(Row));
    out->letters = (uint32_t)search->letters.length;
}

void lens_search_take(Glance *glances, size_t ng, Row *rows, size_t nr, uint8_t *letters, size_t nl, float *ends, size_t ne) {
    [search->glances getBytes:glances length:ng * sizeof *glances];
    [search->rows getBytes:rows length:nr * sizeof *rows];
    [search->letters getBytes:letters length:nl];
    [search->ends getBytes:ends length:ne * sizeof *ends];
}

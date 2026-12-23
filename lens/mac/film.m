// Reads and decodes the video of a take. AVFoundation says where each compressed picture lies in the
// file, VideoToolbox decodes them, and everything that shows pictures asks a `Lane` for them.
#import "compose.h"
#include <fcntl.h>
#include <pthread.h>
#include <unistd.h>

// R', G' and B' from stored values of `bits` per channel, for the matrix with these luma weights.
static simd_float4x4 from_ycbcr(double red, double blue, int bits, bool full) {
    double top = bits == 8 ? 255 : 65535.0 / 64;     // The code a stored 1.0 stands for.
    double unit = 1 << (bits - 8);
    double y = top / (full ? (1 << bits) - 1 : 219 * unit), y0 = full ? 0 : 16 * unit / top;
    double c = top / (full ? (1 << bits) - 1 : 224 * unit), c0 = 128 * unit / top;
    double green = 1 - red - blue;
    double r_cr = 2 * (1 - red) * c, b_cb = 2 * (1 - blue) * c;
    double g_cb = -b_cb * blue / green, g_cr = -r_cr * red / green;
    return simd_matrix(simd_make_float4(y, y, y, 0), simd_make_float4(0, g_cb, b_cb, 0), simd_make_float4(r_cr, g_cr, 0, 0),
                       simd_make_float4(-y * y0 - r_cr * c0, -y * y0 - (g_cb + g_cr) * c0, -y * y0 - b_cb * c0, 1));
}

static bool tagged(CVPixelBufferRef buffer, CFStringRef key, CFStringRef value) {
    CFTypeRef tag = CVBufferCopyAttachment(buffer, key, NULL);
    bool same = tag && CFEqual(tag, value);
    if (tag) CFRelease(tag);
    return same;
}

@implementation Still

- (instancetype)initWithBuffer:(CVPixelBufferRef)b at:(uint32_t)place {
    self = [super init];
    buffer = CVPixelBufferRetain(b);
    at = place;
    source.size = simd_make_float2(CVPixelBufferGetWidth(b), CVPixelBufferGetHeight(b));
    source.part.zw = source.size;
    source.planar = CVPixelBufferIsPlanar(b);
    if (source.planar) {
        OSType type = CVPixelBufferGetPixelFormatType(b);
        bool deep = type == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange || type == kCVPixelFormatType_420YpCbCr10BiPlanarFullRange;
        bool full = type == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange || type == kCVPixelFormatType_420YpCbCr10BiPlanarFullRange;
        plane[0] = plane_texture(b, 0, deep ? MTLPixelFormatR16Unorm : MTLPixelFormatR8Unorm);
        plane[1] = plane_texture(b, 1, deep ? MTLPixelFormatRG16Unorm : MTLPixelFormatRG8Unorm);
        double red = 0.2126, blue = 0.0722;
        if (tagged(b, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_601_4)) red = 0.299, blue = 0.114;
        if (tagged(b, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_2020)) red = 0.2627, blue = 0.0593;
        source.to_rgb = from_ycbcr(red, blue, deep ? 10 : 8, full);
        source.chroma = simd_make_float2(0.5, 1);
        if (tagged(b, kCVImageBufferChromaLocationTopFieldKey, kCVImageBufferChromaLocation_TopLeft)) source.chroma = 0.5;
        if (tagged(b, kCVImageBufferChromaLocationTopFieldKey, kCVImageBufferChromaLocation_Center)) source.chroma = 1;
    } else {
        plane[0] = plane_texture(b, 0, MTLPixelFormatBGRA8Unorm);
        plane[1] = plane[0];
        source.to_rgb = matrix_identity_float4x4;
    }
    // The transfer tag is left alone on purpose. Screens hand over sRGB values, and a video tagged
    // 709 that holds them would come out lighter if the tag were believed.
    source.to_srgb = matrix_identity_float3x3;
    if (tagged(b, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_P3_D65))
        source.to_srgb = simd_matrix(simd_make_float3(1.2249, -0.0420, -0.0197), simd_make_float3(-0.2247, 1.0419, -0.0786), simd_make_float3(0, 0, 1.0979));
    if (tagged(b, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_2020))
        source.to_srgb = simd_matrix(simd_make_float3(1.6605, -0.1246, -0.0182), simd_make_float3(-0.5876, 1.1329, -0.1006), simd_make_float3(-0.0728, -0.0083, 1.1187));
    return self;
}

- (instancetype)initWithTexture:(id<MTLTexture>)t {
    self = [super init];
    plane[0] = plane[1] = t;
    source = (Source) { .to_rgb = matrix_identity_float4x4, .to_srgb = matrix_identity_float3x3, .size = simd_make_float2(t.width, t.height), .part = simd_make_float4(0, 0, t.width, t.height), .planar = 2 };
    return self;
}

- (void)dealloc { CVPixelBufferRelease(buffer); }

@end

@implementation Film

- (instancetype)initWithAsset:(AVURLAsset *)asset {
    self = [super init];
    fd = -1;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    __block AVAssetTrack *track = nil;
    [asset loadTracksWithMediaType:AVMediaTypeVideo completionHandler:^(NSArray<AVAssetTrack *> *tracks, NSError *e) {
        track = tracks.firstObject;
        dispatch_semaphore_signal(done);
    }];
    dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
    AVSampleCursor *c = [track makeSampleCursorAtFirstSampleInDecodeOrder];
    if (!c) return nil;
    fd = open(asset.URL.fileSystemRepresentation, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return nil;
    CMVideoFormatDescriptionRef format = [c copyCurrentSampleFormatDescription];
    CMVideoDimensions dim = CMVideoFormatDescriptionGetDimensions(format);
    NSMutableArray *found = [NSMutableArray arrayWithObject:CFBridgingRelease(format)];
    formats = found;
    size = simd_make_float2(dim.width, dim.height);
    duration = CMTimeGetSeconds(CMTimeRangeGetEnd(track.timeRange));

    // An edit list may start the track late or skip its first pictures.
    double shift = 0;
    for (AVAssetTrackSegment *s in track.segments) {
        if (s.empty) continue;
        shift = CMTimeGetSeconds(s.timeMapping.target.start) - CMTimeGetSeconds(s.timeMapping.source.start);
        break;
    }

    uint32_t room = 1024;
    samples = malloc(room * sizeof *samples);
    int64_t moved;
    uint32_t key = 0;
    do {
        AVSampleCursorStorageRange at = c.currentSampleStorageRange;
        if (at.offset < 0) return nil;
        if (count == room) samples = realloc(samples, (room *= 2) * sizeof *samples);
        AVSampleCursorSyncInfo sync = c.currentSampleSyncInfo;
        if (sync.sampleIsFullSync || sync.sampleIsPartialSync) key = count;
        if (key == count && track.formatDescriptions.count > 1) {
            id own = CFBridgingRelease([c copyCurrentSampleFormatDescription]);
            if (!CFEqual((__bridge CFTypeRef)own, (__bridge CFTypeRef)found.lastObject)) [found addObject:own];
        }
        double pts = CMTimeGetSeconds(c.presentationTimeStamp) + shift;
        samples[count] = (Sample) { .pts = pts, .offset = at.offset, .size = (uint32_t)at.length, .key = key, .format = (uint32_t)found.count - 1 };
        // A picture shown before its own key frame leans on the group before that as well.
        if (key > 0 && pts < samples[key].pts) samples[count].key = samples[key - 1].key;
        count++;
        @autoreleasepool { moved = [c stepInDecodeOrderByCount:1]; }
    } while (moved == 1);

    order = malloc(count * sizeof *order);
    for (uint32_t i = 0; i < count; i++) order[i] = i;
    const Sample *all = samples;
    qsort_b(order, count, sizeof *order, ^int(const void *a, const void *b) {
        double x = all[*(const uint32_t *)a].pts, y = all[*(const uint32_t *)b].pts;
        return (x > y) - (x < y);
    });
    for (uint32_t i = 0; i < count; i++) samples[order[i]].shown = i;
    return self;
}

- (uint32_t)at:(double)seconds {
    // A frame time that went through a file's timescale can land a hair past the time asked for.
    seconds += 1e-4;
    uint32_t lo = 0, hi = count;
    while (hi - lo > 1) {
        uint32_t mid = (lo + hi) / 2;
        if (samples[order[mid]].pts <= seconds) lo = mid; else hi = mid;
    }
    return lo;
}

- (bool)covers:(double)seconds { return fabs(seconds - samples[order[[self at:seconds]]].pts) < 0.5; }

- (void)dealloc {
    if (fd >= 0) close(fd);
    free(samples);
    free(order);
}

@end

enum { MOST_IN_FLIGHT = 8 };

static void end(VTDecompressionSessionRef vt) {
    VTDecompressionSessionWaitForAsynchronousFrames(vt);
    VTDecompressionSessionInvalidate(vt);
    CFRelease(vt);
}

@implementation Lane {
    Film *film;
    pthread_mutex_t lock;
    pthread_cond_t changed;
    uint32_t wanted[MOST_WANTED];
    uint32_t wants;
    Still *held[MOST_WANTED];
    Still *last;             // The newest picture, wanted still or not.
    uint32_t in_flight;
    uint8_t *pending;        // 1 for each picture the decoder was asked to hand over.
    uint8_t *broken;         // 1 for each picture the decoder refused.
    uint8_t *retried;        // 1 for each picture that failed and got a new session.
    bool lost;               // Something failed. The system may have ended the decoder, so make a new one.
    uint32_t session;        // Counts them. One that was lost may still answer, or never.
    bool stopped;
}

- (instancetype)initWithFilm:(Film *)f {
    self = [super init];
    film = f;
    pthread_mutex_init(&lock, NULL);
    pthread_cond_init(&changed, NULL);
    pending = calloc(f->count, 1);
    broken = calloc(f->count, 1);
    retried = calloc(f->count, 1);
    dispatch_queue_attr_t attr = dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0);
    dispatch_async(dispatch_queue_create("bloodshot.decode", attr), ^{ [self run]; });
    return self;
}

- (void)dealloc {
    pthread_mutex_destroy(&lock);
    pthread_cond_destroy(&changed);
    free(pending);
    free(broken);
    free(retried);
}

- (bool)is_wanted:(uint32_t)at {
    for (uint32_t i = 0; i < wants; i++) if (wanted[i] == at) return true;
    return false;
}

- (Still *)find:(uint32_t)at {
    for (int i = 0; i < MOST_WANTED; i++) if (held[i] && held[i]->at == at) return held[i];
    return nil;
}

- (void)want:(const uint32_t *)list count:(uint32_t)n {
    pthread_mutex_lock(&lock);
    if (n != wants || memcmp(list, wanted, n * sizeof *list)) {
        memcpy(wanted, list, n * sizeof *list);
        wants = n;
        for (int i = 0; i < MOST_WANTED; i++) if (held[i] && ![self is_wanted:held[i]->at]) held[i] = nil;
        pthread_cond_broadcast(&changed);
    }
    pthread_mutex_unlock(&lock);
}

- (Still *)look:(uint32_t)at {
    pthread_mutex_lock(&lock);
    Still *p = [self find:at];
    pthread_mutex_unlock(&lock);
    return p;
}

- (Still *)nearest:(uint32_t)at side:(int)side {
    pthread_mutex_lock(&lock);
    Still *best = nil;
    int64_t least = INT64_MAX;
    for (int i = -1; i < MOST_WANTED; i++) {
        Still *p = i < 0 ? last : held[i];
        int64_t off = p ? (int64_t)p->at - at : 0;
        if (p && off * side >= 0 && llabs(off) < least) best = p, least = llabs(off);
    }
    pthread_mutex_unlock(&lock);
    return best;
}

- (Still *)wait:(uint32_t)at {
    pthread_mutex_lock(&lock);
    Still *p;
    while (!(p = [self find:at]) && !broken[at] && !stopped) pthread_cond_wait(&changed, &lock);
    pthread_mutex_unlock(&lock);
    return p;
}

- (void)stop {
    pthread_mutex_lock(&lock);
    stopped = true;
    pthread_cond_broadcast(&changed);
    pthread_mutex_unlock(&lock);
}

- (void)take:(CVPixelBufferRef)buffer at:(uint32_t)at asked:(bool)asked status:(OSStatus)status from:(uint32_t)from {
    Still *p = buffer ? [[Still alloc] initWithBuffer:buffer at:at] : nil;
    pthread_mutex_lock(&lock);
    if (from != session) {
        pthread_mutex_unlock(&lock);
        return;
    }
    in_flight--;
    bool damaged = status == kVTVideoDecoderBadDataErr || status == kVTVideoDecoderReferenceMissingErr;
    // Any other failure may be the session's, so the picture gets one more try in a new one.
    bool suspect = !damaged && (status != noErr || (asked && !p));
    bool again = suspect && !retried[at];
    lost |= again;
    retried[at] = suspect;
    if (asked) {
        pending[at] = 0;
        if (p) last = p;
        if (!p) broken[at] = !again;
        else if ([self is_wanted:at]) {
            for (int i = 0; i < MOST_WANTED; i++) if (!held[i]) { held[i] = p; break; }
        }
    }
    pthread_cond_broadcast(&changed);
    pthread_mutex_unlock(&lock);
}

// The first wanted picture nobody is working on, as its decode place, or -1.
- (int64_t)target {
    for (uint32_t i = 0; i < wants; i++) {
        uint32_t at = wanted[i];
        if (!pending[at] && !broken[at] && ![self find:at]) return film->order[at];
    }
    return -1;
}

- (void)run {
    // Whatever the decoder makes natively. Nothing is converted on the way to the GPU.
    NSDictionary *out = @{
        (id)kCVPixelBufferPixelFormatTypeKey: @[ @(kCVPixelFormatType_420YpCbCr8BiPlanarFullRange), @(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange),
                                                 @(kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange), @(kCVPixelFormatType_420YpCbCr10BiPlanarFullRange),
                                                 @(kCVPixelFormatType_32BGRA) ],
        (id)kCVPixelBufferMetalCompatibilityKey: @YES,
        (id)kCVPixelBufferIOSurfacePropertiesKey: @{},
    };
    VTDecompressionSessionRef vt = NULL;
    uint32_t next = UINT32_MAX, began = 0, format = 0;
    int64_t target = -1;
    pthread_mutex_lock(&lock);
    while (!stopped) {
        if (lost) {
            // There is none when it failed while the pictures of another recording were being finished.
            if (vt) VTDecompressionSessionInvalidate(vt), CFRelease(vt);
            vt = NULL;
            session++;
            in_flight = 0;
            memset(pending, 0, film->count);
            lost = false;
        }
        if (!vt) {
            next = UINT32_MAX;
            if (VTDecompressionSessionCreate(NULL, (__bridge CMFormatDescriptionRef)film->formats[format], NULL, (__bridge CFDictionaryRef)out, NULL, &vt) != noErr) {
                memset(broken, 1, film->count);
                pthread_cond_broadcast(&changed);
                break;
            }
        }
        // A picture once begun is finished, however far its watcher has moved on. A scrub would
        // otherwise be chased for ever and never seen.
        if (target < 0) target = [self target];
        if (target < 0 || in_flight >= MOST_IN_FLIGHT) {
            pthread_cond_wait(&changed, &lock);
            continue;
        }
        uint32_t key = film->samples[target].key;
        if (next > target || next < key) next = began = key;
        uint32_t now = next++;
        Sample s = film->samples[now];
        if (s.format != format) {
            // Another recording begins here, and its pictures need a decoder of their own.
            pthread_mutex_unlock(&lock);
            end(vt);
            vt = NULL;
            format = s.format;
            pthread_mutex_lock(&lock);
            continue;
        }
        // Shown before the key frame this began at, so it leans on pictures from before that.
        if (s.key < began) continue;
        // The key frame is there long before the last of up to a second of pictures, and stands in for it.
        bool asked = (now == target || now == key || [self is_wanted:s.shown]) && ![self find:s.shown] && !pending[s.shown];
        if (now == target) target = -1;
        if (asked) pending[s.shown] = 1;
        in_flight++;
        uint32_t from = session;
        pthread_mutex_unlock(&lock);

        @autoreleasepool {
            CMBlockBufferRef bytes = NULL;
            CMSampleBufferRef sample = NULL;
            char *into;
            size_t size = s.size;
            CMBlockBufferCreateWithMemoryBlock(NULL, NULL, size, NULL, NULL, 0, size, kCMBlockBufferAssureMemoryNowFlag, &bytes);
            CMBlockBufferGetDataPointer(bytes, 0, NULL, NULL, &into);
            OSStatus ok = pread(film->fd, into, size, s.offset) == (ssize_t)size ? noErr : kVTVideoDecoderBadDataErr;
            if (ok == noErr) ok = CMSampleBufferCreateReady(NULL, bytes, (__bridge CMFormatDescriptionRef)film->formats[format], 1, 0, NULL, 1, &size, &sample);
            if (ok == noErr) {
                VTDecodeFrameFlags how = kVTDecodeFrame_EnableAsynchronousDecompression | (asked ? 0 : kVTDecodeFrame_DoNotOutputFrame);
                ok = VTDecompressionSessionDecodeFrameWithOutputHandler(vt, sample, how, NULL, ^(OSStatus status, VTDecodeInfoFlags flags, CVImageBufferRef image, CMTime pts, CMTime dur) {
                    [self take:image at:s.shown asked:asked status:status from:from];
                });
            }
            // A call that fails never reaches its handler.
            if (ok != noErr) [self take:NULL at:s.shown asked:asked status:ok from:from];
            if (sample) CFRelease(sample);
            CFRelease(bytes);
        }
        pthread_mutex_lock(&lock);
    }
    pthread_mutex_unlock(&lock);
    if (vt) end(vt);
}

@end

// A movie that plays in place of the main display, a camera or a phone, so a whole recording can be tested
// without filming anybody's screen, and on a Mac that is locked.
#import "capture.h"

@implementation StandIn {
    AVAssetTrack *track;
    CGRect part; // pixels
    void (^show)(CVPixelBufferRef, double);
    dispatch_source_t timer;
    // Reads ahead away from the recording's queue. A slow read would look like a recorder that drops frames.
    dispatch_queue_t reading;
    AVAssetReader *reader; // on `reading`
    NSMutableArray *ready; // the next pictures, guarded by itself. NSNull is the end of the movie
    bool stopped; // guarded by `ready`
    CVPixelBufferPoolRef pool;
    double began;
}

static AVAssetTrack *track_of(NSString *path) {
    static NSMutableDictionary<NSString *, AVAssetTrack *> *known;
    static NSMutableArray<AVURLAsset *> *movies; // a track does not keep its movie alive
    static dispatch_once_t once;
    dispatch_once(&once, ^{ known = NSMutableDictionary.new, movies = NSMutableArray.new; });
    @synchronized (known) {
        if (known[path]) return known[path];
        AVURLAsset *movie = [AVURLAsset assetWithURL:[NSURL fileURLWithPath:path]];
        dispatch_semaphore_t loaded = dispatch_semaphore_create(0);
        [movie loadTracksWithMediaType:AVMediaTypeVideo completionHandler:^(NSArray<AVAssetTrack *> *t, NSError *e) {
            known[path] = t.firstObject;
            dispatch_semaphore_signal(loaded);
        }];
        dispatch_semaphore_wait(loaded, DISPATCH_TIME_FOREVER);
        [movies addObject:movie];
        return known[path];
    }
}

+ (double)scale { return track_of(screen_movie).naturalSize.width / CGDisplayBounds(CGMainDisplayID()).size.width; }

+ (CGRect)window {
    CGSize all = CGDisplayBounds(CGMainDisplayID()).size;
    return CGRectMake((all.width - 1200) / 2, (all.height - 800) / 2, 1200, 800);
}

- (instancetype)initWithMovie:(NSString *)path part:(CGRect)pixels show:(void (^)(CVPixelBufferRef, double))block {
    self = [super init];
    track = track_of(path);
    part = CGRectIsNull(pixels) ? (CGRect){CGPointZero, track.naturalSize} : pixels, show = block;
    _format = kCVPixelFormatType_420YpCbCr8BiPlanarFullRange;
    return self;
}

- (void)rewind {
    reader = [AVAssetReader assetReaderWithAsset:track.asset error:nil];
    [reader addOutput:[AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:track outputSettings:@{
        (id)kCVPixelBufferPixelFormatTypeKey: @(_format),
        (id)kCVPixelBufferIOSurfacePropertiesKey: @{},
        (id)kCVPixelBufferMetalCompatibilityKey: @YES,
    }]];
    [reader startReading];
}

- (void)readAhead {
    enum { AHEAD = 12 };
    for (;;) {
        @synchronized (ready) { if (stopped || ready.count >= AHEAD) return; }
        id next = CFBridgingRelease([reader.outputs[0] copyNextSampleBuffer]);
        @synchronized (ready) { [ready addObject:next ?: NSNull.null]; }
        if (!next) [self rewind];
    }
}

- (void)startOn:(dispatch_queue_t)queue {
    ready = NSMutableArray.new;
    reading = dispatch_queue_create("bloodshot.stand-in", DISPATCH_QUEUE_SERIAL);
    dispatch_sync(reading, ^{ [self rewind], [self readAhead]; });
    began = host_now();
    timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, DISPATCH_TIMER_STRICT, queue);
    dispatch_source_set_timer(timer, DISPATCH_TIME_NOW, NSEC_PER_SEC / 240, 0);
    dispatch_source_set_event_handler(timer, ^{ [self tick]; });
    dispatch_activate(timer);
}

- (void)tick {
    double now = host_now();
    id newest = nil;
    @synchronized (ready) {
        for (id next; (next = ready.firstObject); [ready removeObjectAtIndex:0]) {
            if (next == NSNull.null) began = now;
            else if (began + CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp((__bridge CMSampleBufferRef)next)) <= now) newest = next;
            else break;
        }
    }
    if (!newest) return;
    CMSampleBufferRef b = (__bridge CMSampleBufferRef)newest;
    CVPixelBufferRef p = [self cut:CMSampleBufferGetImageBuffer(b)];
    show(p, began + CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(b)));
    CVPixelBufferRelease(p);
    dispatch_async(reading, ^{ [self readAhead]; });
}

- (CVPixelBufferRef)cut:(CVPixelBufferRef)whole CF_RETURNS_RETAINED {
    size_t w = (size_t)part.size.width, h = (size_t)part.size.height;
    if (w == CVPixelBufferGetWidth(whole) && h == CVPixelBufferGetHeight(whole)) return CVPixelBufferRetain(whole);
    if (!pool) CVPixelBufferPoolCreate(NULL, NULL, (__bridge CFDictionaryRef)@{
        (id)kCVPixelBufferPixelFormatTypeKey: @(_format),
        (id)kCVPixelBufferWidthKey: @(w), (id)kCVPixelBufferHeightKey: @(h),
        (id)kCVPixelBufferIOSurfacePropertiesKey: @{},
    }, &pool);
    CVPixelBufferRef out = NULL;
    CVPixelBufferPoolCreatePixelBuffer(NULL, pool, &out);
    CVBufferPropagateAttachments(whole, out);
    CVPixelBufferLockBaseAddress(whole, kCVPixelBufferLock_ReadOnly);
    CVPixelBufferLockBaseAddress(out, 0);
    // Both planes have as many bytes in a row as there are pixels. The second has half the rows.
    size_t x = (size_t)part.origin.x & ~1ul, y = (size_t)part.origin.y & ~1ul;
    for (size_t plane = 0; plane < 2; plane++) {
        size_t from = CVPixelBufferGetBytesPerRowOfPlane(whole, plane), to = CVPixelBufferGetBytesPerRowOfPlane(out, plane);
        const char *src = (const char *)CVPixelBufferGetBaseAddressOfPlane(whole, plane) + (y >> plane) * from + x;
        char *dst = CVPixelBufferGetBaseAddressOfPlane(out, plane);
        for (size_t row = 0; row < h >> plane; row++) memcpy(dst + row * to, src + row * from, w);
    }
    CVPixelBufferUnlockBaseAddress(out, 0);
    CVPixelBufferUnlockBaseAddress(whole, kCVPixelBufferLock_ReadOnly);
    return out;
}

- (void)stop {
    if (timer) dispatch_source_cancel(timer);
    timer = nil;
    if (ready) @synchronized (ready) { stopped = true; [ready removeAllObjects]; }
    CVPixelBufferPoolRelease(pool);
    pool = NULL;
}

@end

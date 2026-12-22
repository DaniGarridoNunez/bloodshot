// A movie that plays in place of the main display, so a whole recording can be tested without
// filming anybody's screen, and on a Mac that is locked.
#import "capture.h"

@implementation StandIn {
    CGRect part; // pixels
    void (^show)(CVPixelBufferRef, double);
    dispatch_source_t timer;
    AVAssetReader *reader;
    CMSampleBufferRef next;
    CVPixelBufferPoolRef pool;
    double began;
}

+ (AVAssetTrack *)track {
    static AVURLAsset *movie; // a track does not keep its movie alive
    static AVAssetTrack *track;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        movie = [AVURLAsset assetWithURL:[NSURL fileURLWithPath:screen_movie]];
        dispatch_semaphore_t loaded = dispatch_semaphore_create(0);
        [movie loadTracksWithMediaType:AVMediaTypeVideo completionHandler:^(NSArray<AVAssetTrack *> *t, NSError *e) {
            track = t.firstObject;
            dispatch_semaphore_signal(loaded);
        }];
        dispatch_semaphore_wait(loaded, DISPATCH_TIME_FOREVER);
    });
    return track;
}

+ (double)scale { return self.track.naturalSize.width / CGDisplayBounds(CGMainDisplayID()).size.width; }

+ (CGRect)window {
    CGSize all = CGDisplayBounds(CGMainDisplayID()).size;
    return CGRectMake((all.width - 1200) / 2, (all.height - 800) / 2, 1200, 800);
}

- (instancetype)initWithPart:(CGRect)pixels show:(void (^)(CVPixelBufferRef, double))block {
    self = [super init];
    part = pixels, show = block;
    return self;
}

- (void)rewind {
    AVAssetTrack *track = StandIn.track;
    reader = [AVAssetReader assetReaderWithAsset:track.asset error:nil];
    [reader addOutput:[AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:track outputSettings:@{
        (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_420YpCbCr8BiPlanarFullRange),
        (id)kCVPixelBufferIOSurfacePropertiesKey: @{},
    }]];
    [reader startReading];
    next = [reader.outputs[0] copyNextSampleBuffer];
}

- (void)startOn:(dispatch_queue_t)queue {
    [self rewind];
    began = host_now();
    timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, DISPATCH_TIMER_STRICT, queue);
    dispatch_source_set_timer(timer, DISPATCH_TIME_NOW, NSEC_PER_SEC / 240, 0);
    dispatch_source_set_event_handler(timer, ^{ [self tick]; });
    dispatch_activate(timer);
}

- (void)tick {
    double now = host_now();
    CMSampleBufferRef newest = NULL;
    while (next && began + CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(next)) <= now) {
        if (newest) CFRelease(newest);
        newest = next;
        next = [reader.outputs[0] copyNextSampleBuffer];
    }
    if (newest) {
        CVPixelBufferRef p = [self cut:CMSampleBufferGetImageBuffer(newest)];
        show(p, began + CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(newest)));
        CVPixelBufferRelease(p);
        CFRelease(newest);
    }
    if (!next) {
        began = now;
        [self rewind];
    }
}

- (CVPixelBufferRef)cut:(CVPixelBufferRef)whole CF_RETURNS_RETAINED {
    size_t w = (size_t)part.size.width, h = (size_t)part.size.height;
    if (w == CVPixelBufferGetWidth(whole) && h == CVPixelBufferGetHeight(whole)) return CVPixelBufferRetain(whole);
    if (!pool) CVPixelBufferPoolCreate(NULL, NULL, (__bridge CFDictionaryRef)@{
        (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_420YpCbCr8BiPlanarFullRange),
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
    [reader cancelReading];
    if (next) CFRelease(next);
    next = NULL;
    CVPixelBufferPoolRelease(pool);
    pool = NULL;
}

@end

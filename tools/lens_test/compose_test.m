// Checks the compositing half of `lens` from outside: makes a take whose every frame says which one it
// is, then looks at the pixels and samples that come back. Run through scripts/test_compose.sh.
//
//   compose_test make TAKE       writes the take the checks read
//   compose_test look TAKE       colours, geometry, pointer, camera, cuts, motion blur
//   compose_test ink TAKE        covers and text
//   compose_test loupe TAKE      loupes
//   compose_test crop TAKE       a part of the picture instead of all of it. SHOW as below
//   compose_test callout TAKE    words and arrows on the picture
//   compose_test play TAKE       preview, scrubbing, playing, strip and waves. Measures time
//   compose_test caption TAKE    captions that follow the voice, their looks and places. SHOW as below
//   compose_test movie TAKE      the three film formats
//   compose_test rest TAKE       GIF, cancelling, and places that cannot be written
//   compose_test odd TAKE        high speed, loud sound, closing during an export, a take as recorded
//   compose_test voice TAKE      the microphone cleaned up. Speech is read from build/speech.wav
//   compose_test song TAKE       music under the video
//   compose_test person TAKE     the camera's background blurred and removed. SHOW=<folder> keeps the pictures
//   compose_test face TAKE       the face found in the camera, and kept in the middle. SHOW as well
//   compose_test join TAKE       two recordings made one, read back
//   compose_test adopt FOLDER    the movies of scripts/movies.sh made recordings
//   compose_test adoption MOVIE  how long that takes for one, and how fast it can be edited then
//   compose_test unjoined TAKE   the same when it goes wrong, or somebody kills it
//   compose_test bench TAKE      speed of export, preview and scrubbing on a 4K take
//   compose_test stills FOLDER   pictures to look at
//   compose_test over FOLDER     the same for covers and text
//   compose_test captions FOLDER the same for every look of the captions
#define Style MacStyle
#import <AVFoundation/AVFoundation.h>
#import <AppKit/AppKit.h>
#import <ImageIO/ImageIO.h>
#import <VideoToolbox/VideoToolbox.h>
#import <objc/runtime.h>
#include <sys/resource.h>
#include <sys/stat.h>
#undef Style
#import "encode.h"
#import "lens.h"

enum { BG_COLOR, BG_MESH, BG_IMAGE, BG_SILK, BG_WAVES, BG_RAYS, BG_PETALS };
enum { IDLE = 0, FINISHING = 4, DONE = 5, FAILED = 6, WORKING = 7 };
enum { HEVC, H264, PRORES, GIF };
enum { CALL_TEXT, CALL_PLATE, CALL_ARROW };

static int failures, checks;
static NSString *folder;       // This run's own, deleted at its end.
static NSString *take_folder;

static void check(bool ok, NSString *what, ...) {
    va_list args;
    va_start(args, what);
    NSString *s = [[NSString alloc] initWithFormat:what arguments:args];
    va_end(args);
    checks++;
    failures += !ok;
    printf("%s  %s\n", ok ? "pass" : "FAIL", s.UTF8String);
    fflush(stdout);
}

static double clock_now(void) { return CACurrentMediaTime(); }

static NSString *last_error(void) {
    uint8_t b[1024];
    size_t n = lens_error(b, sizeof b);
    return [[NSString alloc] initWithBytes:b length:n encoding:NSUTF8StringEncoding];
}

static NSString *in_folder(NSString *name) { return [folder stringByAppendingPathComponent:name]; }
static NSString *in_take(NSString *name) { return [take_folder stringByAppendingPathComponent:name]; }

// Lets the run loop turn, as the app's does, until `done` or the time is up.
static bool spin(double seconds, bool (^done)(void)) {
    double end = clock_now() + seconds;
    while (clock_now() < end) {
        if (done && done()) return true;
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.004]];
    }
    return done && done();
}

// Pictures in memory: BGRA, opaque.

typedef struct {
    int w, h;
    uint8_t *at;
} Pixels;

typedef struct { int r, g, b; } RGB;

static Pixels pixels_new(int w, int h) { return (Pixels) { w, h, calloc((size_t)w * h, 4) }; }

static RGB px(Pixels p, double x, double y) {
    const uint8_t *c = p.at + 4 * ((size_t)y * p.w + (size_t)x);
    return (RGB) { c[2], c[1], c[0] };
}

static int apart(RGB a, RGB b) { return MAX(abs(a.r - b.r), MAX(abs(a.g - b.g), abs(a.b - b.b))); }

static CGContextRef painter(Pixels p) {
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef c = CGBitmapContextCreate(p.at, p.w, p.h, 8, p.w * 4, space, (uint32_t)kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(space);
    CGContextTranslateCTM(c, 0, p.h);
    CGContextScaleCTM(c, 1, -1);
    return c;
}

static Pixels pixels_load(NSString *path, size_t index) {
    CGImageSourceRef file = CGImageSourceCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path], NULL);
    CGImageRef image = file ? CGImageSourceCreateImageAtIndex(file, index, NULL) : NULL;
    if (file) CFRelease(file);
    if (!image) return (Pixels) {};
    Pixels p = pixels_new((int)CGImageGetWidth(image), (int)CGImageGetHeight(image));
    CGContextRef c = painter(p);
    CGContextTranslateCTM(c, 0, p.h);
    CGContextScaleCTM(c, 1, -1);
    CGContextDrawImage(c, CGRectMake(0, 0, p.w, p.h), image);
    CGContextRelease(c);
    CGImageRelease(image);
    return p;
}

static Pixels pixels_copy(CVPixelBufferRef b) {
    Pixels p = pixels_new((int)CVPixelBufferGetWidth(b), (int)CVPixelBufferGetHeight(b));
    CVPixelBufferLockBaseAddress(b, kCVPixelBufferLock_ReadOnly);
    for (int y = 0; y < p.h; y++) memcpy(p.at + (size_t)y * p.w * 4, (uint8_t *)CVPixelBufferGetBaseAddress(b) + y * CVPixelBufferGetBytesPerRow(b), p.w * 4);
    CVPixelBufferUnlockBaseAddress(b, kCVPixelBufferLock_ReadOnly);
    return p;
}

static void pixels_save(Pixels p, NSString *path) {
    CGContextRef c = painter(p);
    CGImageRef image = CGBitmapContextCreateImage(c);
    CGImageDestinationRef file = CGImageDestinationCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path], CFSTR("public.png"), 1, NULL);
    CGImageDestinationAddImage(file, image, NULL);
    CGImageDestinationFinalize(file);
    CFRelease(file);
    CGImageRelease(image);
    CGContextRelease(c);
}

static double psnr(Pixels a, Pixels b) {
    double sum = 0;
    for (size_t i = 0; i < (size_t)a.w * a.h; i++) for (int k = 0; k < 3; k++) sum += pow(a.at[4 * i + k] - b.at[4 * i + k], 2);
    sum /= 3.0 * a.w * a.h;
    return sum == 0 ? 99 : 10 * log10(255 * 255 / sum);
}

// The take.

enum { FPS = 60, CAM_FPS = 30, BITS = 12 };
static const double CAM_START = 1.0;

static void fill(CGContextRef c, uint32_t rgb, CGRect r) {
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGColorRef color = CGColorCreate(space, (CGFloat[]) { (rgb >> 16 & 255) / 255.0, (rgb >> 8 & 255) / 255.0, (rgb & 255) / 255.0, 1 });
    CGContextSetFillColorWithColor(c, color);
    CGContextFillRect(c, r);
    CGColorRelease(color);
    CGColorSpaceRelease(space);
}

// Of lens/mac/ink.m.
extern NSFont *system_font(double size, NSFontWeight weight);

static void write_text(CGContextRef c, NSString *s, double x, double y, double size, NSFontWeight weight, uint32_t rgb) {
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:c flipped:YES];
    NSColor *color = [NSColor colorWithSRGBRed:(rgb >> 16 & 255) / 255.0 green:(rgb >> 8 & 255) / 255.0 blue:(rgb & 255) / 255.0 alpha:1];
    [s drawAtPoint:NSMakePoint(x, y) withAttributes:@{ NSFontAttributeName: system_font(size, weight), NSForegroundColorAttributeName: color }];
}

// The frame number as black and white squares, most significant first, `side` pixels each.
static void write_number(Pixels p, int number, int x, int y, int side) {
    for (int bit = 0; bit < BITS; bit++) {
        uint32_t v = number >> (BITS - 1 - bit) & 1 ? 0xffffffff : 0xff000000;
        for (int j = 0; j < side; j++) {
            uint32_t *row = (uint32_t *)p.at + (size_t)(y + j) * p.w + x + bit * side;
            for (int i = 0; i < side; i++) row[i] = v;
        }
    }
}

typedef struct { uint32_t rgb; int x; } Patch;
static const Patch patches[] = { { 0x808080, 200 }, { 0xE02040, 440 }, { 0x20A060, 680 }, { 0x3060E0, 920 }, { 0xF0C030, 1160 }, { 0xFFFFFF, 1400 }, { 0x202024, 1640 }, { 0x404040, 1880 } };
enum { SCREEN_W = 2560, SCREEN_H = 1600, PATCH = 200, PATCH_Y = 300, NUMBER_X = 200, NUMBER_Y = 1300, SIDE = 80 };

static Pixels test_screen(void) {
    Pixels p = pixels_new(SCREEN_W, SCREEN_H);
    CGContextRef c = painter(p);
    fill(c, 0xF4F4F6, CGRectMake(0, 0, p.w, p.h));
    for (size_t i = 0; i < sizeof patches / sizeof *patches; i++) fill(c, patches[i].rgb, CGRectMake(patches[i].x, PATCH_Y, PATCH, PATCH));
    for (int i = 0; i < 9; i++) write_text(c, @"The quick brown fox jumps over the lazy dog. 0123456789 {[(<>)]} iIl1|", 200, 620 + i * 66, 26 + 2 * i, NSFontWeightRegular, i % 2 ? 0x1A1A1E : 0x3B5BDB);
    CGContextRelease(c);
    return p;
}

// One channel at 48 kHz that goes on the second track in place of its beeps, while it is set.
static const float *spoken;

static CMSampleBufferRef beeps(double from, double seconds, double hz, double offset) {
    enum { RATE = 48000 };
    size_t n = (size_t)(seconds * RATE), size = n * 2 * sizeof(float);
    CMBlockBufferRef bytes;
    CMBlockBufferCreateWithMemoryBlock(NULL, NULL, size, NULL, NULL, 0, size, kCMBlockBufferAssureMemoryNowFlag, &bytes);
    float *v;
    CMBlockBufferGetDataPointer(bytes, 0, NULL, NULL, (char **)&v);
    for (size_t i = 0; i < n; i++) {
        double t = from + (double)i / RATE, into = fmod(t - offset + 1, 1);
        v[2 * i] = v[2 * i + 1] = spoken && offset ? spoken[(size_t)(from * RATE) + i] : t >= offset && into < 0.06 ? 0.4 * sin(2 * M_PI * hz * into) : 0;
    }
    AudioStreamBasicDescription d = { RATE, kAudioFormatLinearPCM, kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked, 8, 1, 8, 2, 32, 0 };
    CMAudioFormatDescriptionRef format;
    CMAudioFormatDescriptionCreate(NULL, &d, 0, NULL, 0, NULL, NULL, &format);
    CMSampleBufferRef s;
    CMAudioSampleBufferCreateReadyWithPacketDescriptions(NULL, bytes, format, n, CMTimeMakeWithSeconds(from, RATE), NULL, &s);
    CFRelease(format);
    CFRelease(bytes);
    return s;
}

static AVAssetWriterInput *aac(void) {
    AVAssetWriterInput *a = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeAudio outputSettings:@{ AVFormatIDKey: @(kAudioFormatMPEG4AAC), AVSampleRateKey: @48000, AVNumberOfChannelsKey: @2, AVEncoderBitRateKey: @192000 }];
    return a;
}

// Screens only hand over pictures that changed, wide screens tag them P3, and a file that is safe
// against a crash is written in fragments. Films are written like that while this is set.
static bool as_recorded;

// True when picture `i` of such a film is there.
static bool kept(int i) { return i % 90 < 40 ? i % 3 != 1 : i % 90 == 60; }

// Writes a film of `frames`, and two tracks of beeps when `sound` is set: 1000 Hz on each second, then
// 440 Hz on each half.
static void write_film(NSString *name, Pixels base, int frames, int fps, bool sound, double megabits, void (^draw)(Pixels, int)) {
    NSURL *url = [NSURL fileURLWithPath:in_take(name)];
    [NSFileManager.defaultManager removeItemAtURL:url error:NULL];
    AVAssetWriter *w = [AVAssetWriter assetWriterWithURL:url fileType:AVFileTypeQuickTimeMovie error:NULL];
    AVAssetWriterInput *v = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:@{
        AVVideoCodecKey: AVVideoCodecTypeHEVC, AVVideoWidthKey: @(base.w), AVVideoHeightKey: @(base.h),
        AVVideoColorPropertiesKey: @{ AVVideoColorPrimariesKey: as_recorded ? AVVideoColorPrimaries_P3_D65 : AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_IEC_sRGB, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2 },
        AVVideoCompressionPropertiesKey: @{ AVVideoAverageBitRateKey: @(megabits * 1e6), AVVideoMaxKeyFrameIntervalKey: @(fps), AVVideoAllowFrameReorderingKey: @(sound), AVVideoExpectedSourceFrameRateKey: @(fps) },
    }];
    NSDictionary *like = @{ (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA), (id)kCVPixelBufferWidthKey: @(base.w), (id)kCVPixelBufferHeightKey: @(base.h), (id)kCVPixelBufferIOSurfacePropertiesKey: @{} };
    // That of the adaptor goes when the writer fails.
    CVPixelBufferPoolRef pool;
    CVPixelBufferPoolCreate(NULL, NULL, (__bridge CFDictionaryRef)like, &pool);
    AVAssetWriterInputPixelBufferAdaptor *a = [AVAssetWriterInputPixelBufferAdaptor assetWriterInputPixelBufferAdaptorWithAssetWriterInput:v sourcePixelBufferAttributes:like];
    [w addInput:v];
    AVAssetWriterInput *tracks[2] = { aac(), aac() };
    if (sound) for (int i = 0; i < 2; i++) [w addInput:tracks[i]];
    if (as_recorded) w.movieFragmentInterval = CMTimeMake(1, 1);
    [w startWriting];
    [w startSessionAtSourceTime:kCMTimeZero];
    // Each track goes in by itself. The writer holds the pictures back until it has the sound that goes with
    // them, and the other way round, so whoever hands over all three in turn can wait for ever.
    if (sound) for (int t = 0; t < 2; t++) {
        AVAssetWriterInput *track = tracks[t];
        __block int second = 0;
        [track requestMediaDataWhenReadyOnQueue:dispatch_queue_create("beeps", NULL) usingBlock:^{
            while (track.readyForMoreMediaData) {
                if (second * fps >= frames) return [track markAsFinished];
                CMSampleBufferRef s = beeps(second, fmin(1, (double)(frames - second * fps) / fps), t ? 440 : 1000, t ? 0.5 : 0);
                [track appendSampleBuffer:s];
                CFRelease(s);
                second++;
            }
        }];
    }
    Pixels p = pixels_new(base.w, base.h);
    for (int i = 0; i < frames; i++) @autoreleasepool {
        if (as_recorded && !kept(i)) continue;
        while (!v.readyForMoreMediaData) usleep(500);
        memcpy(p.at, base.at, (size_t)p.w * p.h * 4);
        draw(p, i);
        CVPixelBufferRef b;
        CVPixelBufferPoolCreatePixelBuffer(NULL, pool, &b);
        CVPixelBufferLockBaseAddress(b, 0);
        for (int y = 0; y < p.h; y++) memcpy((uint8_t *)CVPixelBufferGetBaseAddress(b) + y * CVPixelBufferGetBytesPerRow(b), p.at + (size_t)y * p.w * 4, p.w * 4);
        CVPixelBufferUnlockBaseAddress(b, 0);
        [a appendPixelBuffer:b withPresentationTime:CMTimeMake(i, fps)];
        CVPixelBufferRelease(b);
    }
    [v markAsFinished];
    [w endSessionAtSourceTime:CMTimeMake(frames, fps)];
    __block bool closed = false;
    [w finishWritingWithCompletionHandler:^{ closed = true; }];
    spin(60, ^{ return closed; });
    CVPixelBufferPoolRelease(pool);
    if (w.status != AVAssetWriterStatusCompleted) { printf("cannot write %s: %s\n", name.UTF8String, w.error.description.UTF8String); exit(2); }
    free(p.at);
}

enum { CAM_W = 1280, CAM_H = 720 };

static void write_cursors(void) {
    // A plain green block whose top left corner is the tip, inside a clear margin.
    Pixels p = pixels_new(160, 160);
    CGContextRef c = painter(p);
    fill(c, 0x00C000, CGRectMake(40, 24, 80, 100));
    CGContextRelease(c);
    pixels_save(p, in_take(@"cursor-0.png"));
    free(p.at);
    [@"0 10 6 40 40\n" writeToFile:in_take(@"cursors.txt") atomically:YES encoding:NSUTF8StringEncoding error:NULL];
}

static void write_take(double seconds) {
    Pixels screen = test_screen();
    write_film(@"screen.mov", screen, (int)(seconds * FPS), FPS, true, 40, ^(Pixels p, int i) { write_number(p, i, NUMBER_X, NUMBER_Y, SIDE); });
    free(screen.at);
    Pixels cam = pixels_new(CAM_W, CAM_H);
    CGContextRef c = painter(cam);
    fill(c, 0xD04040, CGRectMake(0, 0, CAM_W / 2, CAM_H));
    fill(c, 0x4060D0, CGRectMake(CAM_W / 2, 0, CAM_W / 2, CAM_H));
    CGContextRelease(c);
    write_film(@"camera.mov", cam, (int)((seconds - CAM_START) * CAM_FPS), CAM_FPS, false, 12, ^(Pixels p, int i) { write_number(p, i, 160, 320, 80); });
    free(cam.at);
    write_cursors();
}

// Edits.

static Frame plain(double src) {
    return (Frame) { .src = src, .zoom = 1, .cx = 0.5, .cy = 0.5, .cur_x = 0.5, .cur_y = 0.5, .cur_scale = 1, .ring_t = 1, .cam_x = 0.5, .cam_y = 0.5, .cam_w = 0.2, .cam_h = 0.2 };
}

static blood_f32x4 rgb(uint32_t c) { return (blood_f32x4) { (c >> 16 & 255) / 255.0f, (c >> 8 & 255) / 255.0f, (c & 255) / 255.0f, 1 }; }

// The picture filling a canvas of its own shape.
static Style bare(void) {
    return (Style) { .card = { 0, 0, 1, 1 }, .bg0 = rgb(0xFF00FF), .cam_uv = { 0, 0, 1, 1 }, .crop = { 0, 0, 1, 1 }, .cur_pt = 1 / 800.0f, .aspect = 1.6f };
}

static double length_of(const Cut *cuts, size_t n) {
    double sum = 0;
    for (size_t i = 0; i < n; i++) sum += (cuts[i].b - cuts[i].a) / cuts[i].speed;
    return sum;
}

static double source_at(const Cut *cuts, size_t n, double t) {
    for (size_t i = 0; i < n; i++) {
        double len = (cuts[i].b - cuts[i].a) / cuts[i].speed;
        if (t < len) return cuts[i].a + t * cuts[i].speed;
        t -= len;
    }
    return cuts[n - 1].b;
}

// Sets cuts and one frame for each moment, `shape` changing what it likes.
static uint32_t lay(const Cut *cuts, size_t n, uint32_t fps, float volume, void (^shape)(Frame *, uint32_t)) {
    uint32_t count = MAX(1, (uint32_t)(length_of(cuts, n) * fps + 1e-6));
    Frame *f = calloc(count, sizeof *f);
    for (uint32_t i = 0; i < count; i++) {
        f[i] = plain(source_at(cuts, n, (double)i / fps));
        if (shape) shape(&f[i], i);
    }
    lens_cut(cuts, n, volume, volume);
    lens_frames(f, count, fps);
    free(f);
    return count;
}

static const uint8_t *bytes(NSString *s) { return (const uint8_t *)s.UTF8String; }

static bool write_still(double t, uint32_t w, uint32_t h, NSString *file) {
    lens_still(t, w, h, bytes(file), strlen(file.UTF8String));
    __block Job j;
    spin(20, ^bool { lens_stilled(&j); return j.phase != WORKING; });
    return j.phase == DONE;
}

static Pixels still(double t, uint32_t w, uint32_t h) {
    NSString *file = in_folder(@"still.png");
    if (!write_still(t, w, h, file)) { printf("no still at %.3f: %s\n", t, last_error().UTF8String); exit(2); }
    return pixels_load(file, 0);
}

// After a jump a key frame stands in until up to a second of pictures is decoded.
static Pixels keep_newest(uint32_t w, uint32_t h) {
    __block uint64_t newest = 0;
    __block int quiet = 0;
    spin(4, ^bool {
        uint64_t b = lens_preview(w, h);
        if (b) newest = b;
        quiet = b || !newest ? 0 : quiet + 1;
        return quiet > 75;
    });
    return newest ? pixels_copy((CVPixelBufferRef)newest) : (Pixels) {};
}

// The number in a picture whose card fills it.
static int number_in(Pixels p) {
    double s = (double)p.w / SCREEN_W;
    int n = 0;
    for (int bit = 0; bit < BITS; bit++) n = n << 1 | (px(p, (NUMBER_X + (bit + 0.5) * SIDE) * s, (NUMBER_Y + SIDE / 2) * s).g > 128);
    return n;
}

static bool wait_ready(void) {
    return spin(10, ^bool { Play p; lens_player(&p); return p.ready; });
}

static void open_take(void) {
    lens_open(bytes(take_folder), strlen(take_folder.UTF8String), 2, CAM_START, true, true);
}

static NSString *bench_dir(void) { return [folder stringByAppendingString:@"-bench/.export"]; }
static bool on_bench(void) { return [NSFileManager.defaultManager fileExistsAtPath:bench_dir()]; }

static void begin_export(const Export *e, NSString *path) {
    lens_export(e, bytes(bench_dir()), strlen(bench_dir().UTF8String));
    if (path) lens_export_to(bytes(path), strlen(path.UTF8String), true);
}

static void export_to(NSString *path, Export e, Job *last) {
    begin_export(&e, path);
    __block float before = 0;
    __block bool forward = true;
    __block Job j;
    spin(300, ^bool {
        lens_job(&j);
        forward &= j.progress >= before;
        before = j.progress;
        return j.phase != WORKING && j.phase != FINISHING;
    });
    if (!forward) check(false, @"progress never goes back");
    *last = j;
}

// Reads every picture of a film in order.
static void read_film(NSString *path, void (^each)(CVPixelBufferRef, double)) {
    AVURLAsset *asset = [AVURLAsset assetWithURL:[NSURL fileURLWithPath:path]];
    AVAssetReader *r = [AVAssetReader assetReaderWithAsset:asset error:NULL];
    AVAssetTrack *track = [asset tracksWithMediaType:AVMediaTypeVideo].firstObject;
    AVAssetReaderTrackOutput *o = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:track outputSettings:@{ (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA) }];
    [r addOutput:o];
    [r startReading];
    CMSampleBufferRef s;
    while ((s = [o copyNextSampleBuffer])) @autoreleasepool {
        if (CMSampleBufferGetImageBuffer(s)) each(CMSampleBufferGetImageBuffer(s), CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(s)));
        CFRelease(s);
    }
}

// All the sound of a film, one channel at 48 kHz, or nil.
static NSData *sound_of(NSString *path) {
    AVURLAsset *asset = [AVURLAsset assetWithURL:[NSURL fileURLWithPath:path]];
    AVAssetReader *r = [AVAssetReader assetReaderWithAsset:asset error:NULL];
    AVAssetTrack *track = [asset tracksWithMediaType:AVMediaTypeAudio].firstObject;
    if (!track) return nil;
    AVAssetReaderTrackOutput *o = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:track outputSettings:@{ AVFormatIDKey: @(kAudioFormatLinearPCM), AVSampleRateKey: @48000, AVNumberOfChannelsKey: @1, AVLinearPCMBitDepthKey: @32, AVLinearPCMIsFloatKey: @YES, AVLinearPCMIsBigEndianKey: @NO, AVLinearPCMIsNonInterleaved: @NO }];
    [r addOutput:o];
    [r startReading];
    NSMutableData *all = [NSMutableData data];
    CMSampleBufferRef s;
    while ((s = [o copyNextSampleBuffer])) {
        // By its own time stamp, so an encoder's priming cannot shift anything.
        size_t at = (size_t)llround(CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(s)) * 48000) * 4, size = CMSampleBufferGetTotalSampleSize(s);
        if (all.length < at + size) all.length = at + size;
        CMBlockBufferCopyDataBytes(CMSampleBufferGetDataBuffer(s), 0, size, (uint8_t *)all.mutableBytes + at);
        CFRelease(s);
    }
    return all;
}

// The amplitude of the loudest tone that lasts 40 ms.
static double level_of(NSString *path) {
    NSData *all = sound_of(path);
    const float *v = all.bytes;
    enum { WINDOW = 1920 };
    double top = 0;
    for (size_t i = 0; i + WINDOW <= all.length / 4; i += 240) {
        double sum = 0;
        for (int k = 0; k < WINDOW; k++) sum += v[i + k] * v[i + k];
        top = fmax(top, sqrt(2 * sum / WINDOW));
    }
    return top;
}

// Output seconds at which sound at `hz` starts.
static NSArray<NSNumber *> *beeps_in(NSString *path, double hz) {
    NSData *all = sound_of(path);
    const float *v = all.bytes;
    enum { WINDOW = 240 };
    NSMutableArray *found = [NSMutableArray array];
    bool on = false;
    for (size_t i = 0; i + WINDOW <= all.length / 4; i += 48) {
        double re = 0, im = 0;
        for (int k = 0; k < WINDOW; k++) re += v[i + k] * cos(2 * M_PI * hz * k / 48000), im += v[i + k] * sin(2 * M_PI * hz * k / 48000);
        double level = 2 * hypot(re, im) / WINDOW;
        if (!on && level > 0.12) [found addObject:@((i + WINDOW / 2) / 48000.0)];
        if (level > 0.12) on = true; else if (level < 0.04) on = false;
    }
    return found;
}

// The checks.

// Writes zeros over the pictures `from` to `to` of a film.
static void spoil(NSString *path, long from, long to, int fps) {
    NSURL *film = [NSURL fileURLWithPath:path];
    AVSampleCursor *c = [[[AVURLAsset assetWithURL:film] tracksWithMediaType:AVMediaTypeVideo][0] makeSampleCursorAtFirstSampleInDecodeOrder];
    NSFileHandle *h = [NSFileHandle fileHandleForUpdatingURL:film error:NULL];
    do {
        long at = lround(CMTimeGetSeconds(c.presentationTimeStamp) * fps);
        if (at < from || at >= to) continue;
        AVSampleCursorStorageRange r = c.currentSampleStorageRange;
        [h seekToFileOffset:r.offset];
        [h writeData:[NSMutableData dataWithLength:MIN(r.length, 3000)]];
    } while ([c stepInDecodeOrderByCount:1] == 1);
    [h closeFile];
}

static void colours(void) {
    Cut all = { 0, 2, 1 };
    lay(&all, 1, 60, 1, NULL);
    Style s = bare();
    lens_style(&s);
    Pixels p = still(0.5, SCREEN_W, SCREEN_H);
    int worst = 0;
    for (size_t i = 0; i < sizeof patches / sizeof *patches; i++) {
        uint32_t c = patches[i].rgb;
        worst = MAX(worst, apart(px(p, patches[i].x + PATCH / 2, PATCH_Y + PATCH / 2), (RGB) { c >> 16, c >> 8 & 255, c & 255 }));
    }
    check(worst <= 2, @"colours of the recording come out the same (worst channel off by %d)", worst);
    RGB grey = px(p, 300, 400);
    check(apart(grey, (RGB) { 128, 128, 128 }) <= 2, @"grey 808080 comes out as %02x%02x%02x", grey.r, grey.g, grey.b);
    check(number_in(p) == 30, @"frame at 0.5 s is 30 (is %d)", number_in(p));
    free(p.at);
}

// Where a row or column passes half way between two colours, to a fraction of a pixel.
static double edge(Pixels p, bool across, double fixed, double from, double to, RGB a, RGB b) {
    int step = to > from ? 1 : -1;
    for (int i = (int)from; i != (int)to; i += step) {
        RGB c = across ? px(p, i, fixed) : px(p, fixed, i);
        double span = b.g - a.g, share = (c.g - a.g) / span;
        if (share >= 0.5) {
            RGB before = across ? px(p, i - step, fixed) : px(p, fixed, i - step);
            // Coverage is linear in light, close enough to linear here for half a pixel.
            double was = (before.g - a.g) / span;
            return i + 0.5 - step * (share - 0.5) / fmax(share - was, 1e-6);
        }
    }
    return NAN;
}

static void geometry(void) {
    Cut all = { 0, 2, 1 };
    __block float zoom = 1, cx = 0.5, cy = 0.5;
    void (^shape)(Frame *, uint32_t) = ^(Frame *f, uint32_t i) { f->zoom = zoom, f->cx = cx, f->cy = cy; };
    Style s = bare();
    s.card = (blood_f32x4) { 0.1f, 0.12f, 0.8f, 0.76f };
    s.bg0 = rgb(0x000000);
    s.aspect = 16 / 9.0f;
    lens_style(&s);
    const int W = 1920, H = 1080;
    RGB back = { 0, 0, 0 }, paper = { 244, 244, 246 };
    for (int k = 0; k < 3; k++) {
        zoom = (float[]) { 1, 1.5, 2.6 }[k];
        cx = (float[]) { 0.5, 0.34, 0.2 }[k], cy = (float[]) { 0.5, 0.35, 0.21 }[k];
        lay(&all, 1, 60, 1, shape);
        Pixels p = still(0.5, W, H);
        double left = ((s.card.x - cx) * zoom + 0.5) * W, top = ((s.card.y - cy) * zoom + 0.5) * H;
        double x = edge(p, true, H * 0.6, fmax(left - 40, 0), left + 60, back, paper), y = edge(p, false, W * 0.55, fmax(top - 40, 0), top + 60, back, paper);
        check(fabs(x - left) < 1 && fabs(y - top) < 1, @"at zoom %.1f the card starts at %.1f, %.1f (is %.1f, %.1f)", zoom, left, top, x, y);
        free(p.at);
    }

    // Corners are round, and nothing lighter or darker than its two sides shows along an edge.
    zoom = 1, cx = cy = 0.5;
    s.radius = 0.05f;
    lens_style(&s);
    lay(&all, 1, 60, 1, shape);
    Pixels p = still(0.5, W, H);
    double r = s.radius * H, cut = r * (1 - M_SQRT1_2), left = s.card.x * W, top = s.card.y * H;
    check(px(p, left + cut - 3, top + cut - 3).g < 30 && px(p, left + cut + 3, top + cut + 3).g > 220, @"the corner is a circle of %.0f pixels", r);
    int over = 0;
    for (int x = (int)left - 4; x < left + r + 4; x++) for (int y = (int)top - 4; y < top + r + 4; y++) {
        RGB c = px(p, x, y);
        over = MAX(over, MAX(c.g - 246, abs(c.r - c.g)));
    }
    check(over <= 3, @"no fringe on the corner (%d)", over);
    free(p.at);

    // Wider than the video, a picture slides under a frame that stands still.
    s.card = (blood_f32x4) { -0.4f, 0.12f, 1.8f, 0.76f };
    lens_style(&s);
    Pixels slid[3];
    int stands = 0, turns = 0;
    for (int k = 0; k < 3; k++) {
        cx = (float[]) { 0.1, 0.5, 0.9 }[k];
        double from = s.card.x - cx + 0.5;
        lay(&all, 1, 60, 1, ^(Frame *f, uint32_t i) { f->zoom = 1, f->cx = cx, f->cy = 0.5f, f->cut_l = (0.1 - from) / 1.8, f->cut_r = (from + 1.8 - 0.9) / 1.8; });
        Pixels q = slid[k] = still(0.5, W, H);
        double l = 0.1 * W, t = 0.12 * H;
        stands += px(q, l - 2, H * 0.6).g < 30 && px(q, l + 2, H * 0.6).g > 60 && px(q, W - l - 3, H * 0.6).g > 60 && px(q, W - l + 1, H * 0.6).g < 30;
        turns += px(q, l + cut - 3, t + cut - 3).g < 30 && px(q, l + cut + 3, t + cut + 3).g > 60 && px(q, W - l - cut + 2, t + cut - 3).g < 30 && px(q, W - l - cut - 4, t + cut + 3).g > 60;
    }
    check(stands == 3 && turns == 3, @"a picture wider than the video keeps its sides and its corners in place wherever it is (%d and %d of 3)", stands, turns);
    check(psnr(slid[0], slid[2]) < 30, @"and slides under them (%.0f dB)", psnr(slid[0], slid[2]));
    for (int k = 0; k < 3; k++) free(slid[k].at);
    s.card = (blood_f32x4) { 0.1f, 0.12f, 0.8f, 0.76f };
    cx = 0.5;
    lay(&all, 1, 60, 1, shape);

    // Side by side makes the picture smaller. What is behind it stays, up to the edge.
    s.bg_kind = BG_MESH, s.bg0 = rgb(0x12060A), s.bg1 = rgb(0x7A0F1E), s.bg2 = rgb(0xE5304A), s.bg3 = rgb(0xFF7A59), s.bg4 = rgb(0x2B0B2E);
    lens_style(&s);
    p = still(0.5, W, H);
    zoom = 0.7f, cx = 0.6f;
    lay(&all, 1, 60, 1, shape);
    Pixels away = still(0.5, W, H);
    int moved = 0;
    for (int y = 0; y < H; y++) for (int x = 0; x < W; x += y > 20 && y < H - 20 ? W - 1 : 1) moved = MAX(moved, apart(px(p, x, y), px(away, x, y)));
    check(moved <= 2, @"the backdrop stays while the picture gets smaller (differs by %d)", moved);
    free(p.at);
    free(away.at);
}

// The dark edge of a device around the picture.
static void bezel(void) {
    Cut all = { 0, 2, 1 };
    __block float zoom = 1, slide = 0;
    void (^shape)(Frame *, uint32_t) = ^(Frame *f, uint32_t i) { f->zoom = zoom, f->cx = 0.4f + i * slide, f->cy = 0.4f; };
    Style s = bare();
    s.card = (blood_f32x4) { 0.3f, 0.2f, 0.3f, 0.6f };
    s.radius = 0.08f;
    s.bg0 = rgb(0xFF00FF);
    s.aspect = 16 / 9.0f;
    const int W = 1920, H = 1080;
    RGB paper = { 244, 244, 246 }, glass = { 10, 10, 11 };

    lens_style(&s);
    lay(&all, 1, 60, 1, shape);
    Pixels plain = still(0.5, W, H);
    s.bezel = 0.03f;
    lens_style(&s);
    Pixels p = still(0.5, W, H);
    int inside = 0, outside = 0, light = 0, dark = 255;
    double left = (0.3 - 0.4 + 0.5) * W, top = (0.2 - 0.4 + 0.5) * H, wide = 0.3 * W, high = 0.6 * H, edge_px = s.bezel * H, r = s.radius * H;
    for (int y = 0; y < H; y++) for (int x = 0; x < W; x++) {
        // How far this is from the picture, as the corners have it.
        double qx = fabs(x + 0.5 - left - wide / 2) - wide / 2 + r, qy = fabs(y + 0.5 - top - high / 2) - high / 2 + r;
        double d = hypot(fmax(qx, 0), fmax(qy, 0)) + fmin(fmax(qx, qy), 0) - r;
        RGB c = px(p, x, y);
        if (d < -1) inside = MAX(inside, apart(c, px(plain, x, y)));
        else if (d > edge_px + 1) outside = MAX(outside, apart(c, px(plain, x, y)));
        else if (d > 1 && d < edge_px - 1) light = MAX(light, MAX(c.r, c.b)), dark = MIN(dark, c.g);
    }
    check(inside == 0 && outside == 0, @"a bezel changes neither the picture nor what is around it (%d, %d)", inside, outside);
    check(light < 100 && dark < 20, @"it is dark all the way round, corners too (%d to %d)", dark, light);
    free(plain.at);
    free(p.at);

    s.bg0 = rgb(0xFFFFFF);
    s.shadow = 0.6f;
    lens_style(&s);
    for (int k = 0; k < 3; k++) {
        zoom = (float[]) { 0.4, 1, 2.6 }[k];
        lay(&all, 1, 60, 1, shape);
        p = still(0.5, W, H);
        left = ((0.3 - 0.4) * zoom + 0.5) * W;
        double line = s.bezel * H * zoom, x = edge(p, true, H / 2.0, left - 3, left + 5, glass, paper);
        RGB out = px(p, left - line - 2, H / 2.0), far = px(p, 4, 4), in = px(p, left - line / 2, H / 2.0);
        check(fabs(x - left) < 0.6 && in.g < 20 && out.g < 235 && out.g > 120 && far.g > out.g + 15,
              @"at zoom %.1f it ends at the picture (%.1f, is %.1f) and has the shadow outside (%d, %d far away, %d in it)", zoom, left, x, out.g, far.g, in.g);
        check(apart(px(p, left - line + line * 0.14, H / 2.0), glass) > 40, @"with a line of metal on its rim");
        free(p.at);
    }

    // Nothing of a bright backdrop comes through between the picture and its bezel while both fly past.
    s.bg0 = rgb(0xFF00FF);
    s.shadow = 0;
    s.motion_blur = 1;
    lens_style(&s);
    zoom = 1, slide = 0.01f;
    lay(&all, 1, 60, 1, shape);
    p = still(5 / 60.0, W, H);
    left = (0.3 - 0.45 + 0.5) * W;
    int leak = 0;
    for (int x = left - 6; x < left + 60; x++) { RGB c = px(p, x, H / 2.0); leak = MAX(leak, c.r - c.g); }
    check(leak < 12, @"in motion the two stay one (%d comes through)", leak);
    free(p.at);
}

static void pointer(void) {
    Cut all = { 0, 2, 1 };
    Style s = bare();
    s.card = (blood_f32x4) { 0.1f, 0.1f, 0.8f, 0.8f };
    lens_style(&s);
    const int W = 1920, H = 1200;
    for (int k = 0; k < 2; k++) {
        float zoom = k ? 2 : 1, cx = k ? 0.6f : 0.5f, cy = k ? 0.35f : 0.5f, size = k ? 0.8f : 1;
        lay(&all, 1, 60, 1, ^(Frame *f, uint32_t i) { f->zoom = zoom, f->cx = cx, f->cy = cy, f->cur_x = 0.62f, f->cur_y = 0.05f, f->cur_alpha = 1, f->cur_scale = size; });
        Pixels p = still(0.5, W, H);
        double x = ((0.1 + 0.62 * 0.8 - cx) * zoom + 0.5) * W, y = ((0.1 + 0.05 * 0.8 - cy) * zoom + 0.5) * H;
        // Green on near white: red drops where the pointer begins.
        double unit = s.cur_pt * H * size * zoom, fx = 0, fy = 0;
        for (int i = -20; i < 20 && !fx; i++) if (px(p, x + i, y + 8 * unit).r < 100) fx = floor(x + i);
        for (int i = -20; i < 20 && !fy; i++) if (px(p, x + 8 * unit, y + i).r < 100) fy = floor(y + i);
        check(fabs(fx - x) <= 1.5 && fabs(fy - y) <= 1.5, @"the pointer's tip is at %.1f, %.1f at zoom %.0f (is %.0f, %.0f)", x, y, zoom, fx, fy);
        RGB far = px(p, x + 19 * unit, y + 24 * unit), out = px(p, x + 21.5 * unit, y + 5 * unit);
        check(far.r < 60 && far.g > 150 && out.r > 180, @"and it is 20 by 25 points at its scale");
        free(p.at);
    }
}

static void bubble(void) {
    Cut all = { 0, 4, 1 };
    const int W = 1920, H = 1080;
    Style s = bare();
    s.aspect = 16 / 9.0f;
    void (^shape)(Frame *, uint32_t) = ^(Frame *f, uint32_t i) {
        f->zoom = 2, f->cx = 0.3f, f->cy = 0.3f;
        f->cam_x = 0.8f, f->cam_y = 0.7f, f->cam_h = 0.3f, f->cam_w = 0.3f / (16 / 9.0f), f->cam_r = 0.06f, f->cam_alpha = 1;
    };
    lens_style(&s);
    lay(&all, 1, 60, 1, shape);
    Pixels p = still(2.5, W, H);
    // A square of 324 pixels around (1536, 756), whatever the zoom.
    RGB l = px(p, 1536 - 150, 756 - 100), r = px(p, 1536 + 150, 756 - 100), o = px(p, 1536 - 166, 756), corner = px(p, 1536 - 158, 756 - 158);
    check(l.r > 180 && l.b < 90 && r.b > 180 && r.r < 90, @"the camera sits in its place and is not mirrored");
    check(!(o.r > 190 && o.b < 80) && !(corner.r > 190 && corner.b < 80), @"it ends at its edge and its corners are round");
    free(p.at);

    s.cam_uv = (blood_f32x4) { 1, 0, 0, 1 };
    s.cam_squircle = 1;
    s.cam_border = 0.01f;
    s.cam_border_rgba = rgb(0xFFFFFF);
    lens_style(&s);
    p = still(2.5, W, H);
    l = px(p, 1536 - 130, 756 - 100), r = px(p, 1536 + 130, 756 - 100);
    RGB rim = px(p, 1536 - 157, 756);
    check(l.b > 180 && l.r < 90 && r.r > 180 && r.b < 90, @"u0 > u1 mirrors it");
    check(rim.r > 245 && rim.b > 245, @"its border is inside its edge");
    free(p.at);

    // The whole camera picture, to read its number: 2.5 s is camera second 1.5, frame 45.
    s = bare();
    s.aspect = 16 / 9.0f;
    s.cam_border = 0.01f, s.cam_shadow = 1, s.cam_border_rgba = rgb(0xFFFFFF);
    lens_style(&s);
    lay(&all, 1, 60, 1, ^(Frame *f, uint32_t i) { f->cam_x = f->cam_y = 0.5f, f->cam_w = f->cam_h = 1, f->cam_alpha = 1; });
    p = still(2.5, W, H);
    int n = 0;
    for (int bit = 0; bit < BITS; bit++) n = n << 1 | (px(p, (160 + (bit + 0.5) * 80) * 1.5, 360 * 1.5).g > 128);
    check(n == 45, @"the camera is in step with the screen (frame %d of 45)", n);
    check(px(p, 1, 1).r > 190 && px(p, W - 2, H - 2).b > 190, @"at full size it covers the canvas to its corners, with no border");
    free(p.at);
}

static const Cut edited[] = { { 1, 3, 1 }, { 5, 9, 2 }, { 3.5, 4.5, 0.5 } };

static void cuts(void) {
    Style s = bare();
    lens_style(&s);
    uint32_t count = lay(edited, 3, 60, 1, NULL);
    check(count == 360, @"the cut film runs 6 s (%.3f)", count / 60.0);
    double times[] = { 0, 1.5, 1.9834, 2, 2.5, 3.95, 4, 5, 5.99 };
    for (size_t i = 0; i < sizeof times / sizeof *times; i++) {
        Pixels p = still(times[i], 1280, 800);
        // What the frame at this moment was baked with.
        int want = (int)floor(source_at(edited, 3, floor(times[i] * 60 + 1e-3) / 60) * FPS + 1e-3), got = number_in(p);
        check(got == want, @"output %.3f s shows source frame %d (is %d)", times[i], want, got);
        free(p.at);
    }
}

static void blur(void) {
    Cut all = { 0, 2, 1 };
    const int W = 1920, H = 1200;
    Style s = bare();
    s.card = (blood_f32x4) { 0.1f, 0.1f, 0.8f, 0.8f };
    s.bg0 = rgb(0x000000);
    void (^slide)(Frame *, uint32_t) = ^(Frame *f, uint32_t i) { f->zoom = 1.5f, f->cx = 0.3f + i * 0.02f / 1.5f, f->cy = 0.5f; };
    double width[2];
    for (int k = 0; k < 2; k++) {
        s.motion_blur = k;
        lens_style(&s);
        lay(&all, 1, 60, 1, slide);
        Pixels p = still(3 / 60.0, W, H);
        double left = ((0.1 - (0.3 + 0.04)) * 1.5 + 0.5) * W;
        int from = 0, to = 0, back = 0, last = -1, run = 0, longest = 0;
        for (int x = (int)left - 60; x < left + 60; x++) {
            if (x < 0) continue;
            int g = px(p, x, H * 0.6).g;
            if (g > 8 && !from) from = x;
            if (g < 236) to = x;
            back = MAX(back, last - g);
            run = g == last && g > 8 && g < 236 ? run + 1 : 0;
            longest = MAX(longest, run);
            last = g;
        }
        width[k] = to - from;
        if (k) check(back <= 3 && longest <= 2, @"a moving edge is one smooth ramp, no steps or ghosts (dips %d, flat runs %d)", back, longest);
        free(p.at);
    }
    check(width[0] < 4 && fabs(width[1] - 38.4) < 5, @"it is as wide as the way it moved, 38 pixels (is %.0f, and %.0f without blur)", width[1], width[0]);

    // Nothing moves, so blur changes nothing.
    lay(&all, 1, 60, 1, NULL);
    Pixels a = still(0.5, W, H);
    s.motion_blur = 0;
    lens_style(&s);
    Pixels b = still(0.5, W, H);
    check(psnr(a, b) == 99, @"a still picture is not blurred at all");
    free(a.at);
    free(b.at);
}

// The number is what has to stay secret: it is all that differs between two moments of the take.
static void covers(void) {
    const int W = 1920, H = 1200;
    const double S = W / (double)SCREEN_W;
    Cut early = { 0, 2, 1 }, late = { 7.3, 9.3, 1 };
    Style s = bare();
    lens_style(&s);
    Veil hide = { 0.5, 1.5, (NUMBER_X - 10) / 2560.0f, (NUMBER_Y - 10) / 1600.0f, (SIDE * BITS + 20) / 2560.0f, (SIDE + 20) / 1600.0f, 0 };
    double left = hide.x * W, top = hide.y * H, right = left + hide.w * W, bottom = top + hide.h * H;
    lens_veils(&hide, 1);
    lay(&early, 1, 60, 1, NULL);
    double when[] = { 0.5, 1.0, 1.5 };
    int step = 0, corner = 255;
    for (int i = 0; i < 3; i++) {
        Pixels p = still(when[i], W, H);
        for (int y = ceil(top); y < bottom - 1; y++) for (int x = ceil(left); x < right - 1; x++) step = MAX(step, MAX(apart(px(p, x, y), px(p, x + 1, y)), apart(px(p, x, y), px(p, x, y + 1))));
        for (int k = 0; k < 4; k++) corner = MIN(corner, apart(px(p, k & 1 ? right - 1 : left + 1, k & 2 ? bottom - 1 : top + 1), (RGB) { 244, 244, 246 }));
        free(p.at);
    }
    check(step <= 2, @"a cover is one calm colour from its first moment to its last (neighbours differ by %d)", step);
    check(corner >= 8, @"it covers the corners too");

    // Two beside each other over the green patch. What an agent hears of what is between them follows the same rule:
    // see `drawn` in bloodshot/agent/sight.blood and its test.
    const struct { double tall, apart; bool shows; } pairs[] = { { 320, 15, false }, { 320, 21, true }, { 32, 8, false }, { 32, 14, true } };
    for (int i = 0; i < 4; i++) {
        double x = patches[2].x + PATCH / 2 - pairs[i].apart / 2, y = PATCH_Y + PATCH / 2 - pairs[i].tall / 2;
        Veil two[] = { { 0, 2, (x - 360) / 2560.0f, y / 1600.0f, 360 / 2560.0f, pairs[i].tall / 1600.0f, 0 }, { 0, 2, (x + pairs[i].apart) / 2560.0f, y / 1600.0f, 500 / 2560.0f, pairs[i].tall / 1600.0f, 0 } };
        lens_veils(two, 2);
        // As large as videos get. A cover is a step away from the colour beside it.
        Pixels p = still(1.0, 3456, 2160);
        int green = 0;
        for (int k = 0; k < 60; k++) green += apart(px(p, (int)((x + pairs[i].apart / 2) * p.w / SCREEN_W) - 30 + k, (int)((PATCH_Y + PATCH / 2) * (double)p.h / SCREEN_H)), (RGB) { 0x20, 0xA0, 0x60 }) <= 8;
        free(p.at);
        check(pairs[i].shows ? green >= 2 && green < 20 : green == 0, @"between two covers %.0f pixels high and %.0f apart %d pixels show", pairs[i].tall, pairs[i].apart, green);
    }
    lens_veils(&hide, 1);

    // With a wild zoom and full motion blur, where the picture is smeared over many pixels.
    s.motion_blur = 1;
    lens_style(&s);
    Veil always[] = { hide, hide };
    always[0].a = 0, always[0].b = 12;
    lens_veils(always, 1);
    __block float zoom = 0, small = 1;
    void (^dive)(Frame *, uint32_t) = ^(Frame *f, uint32_t i) { float a = i * zoom; f->zoom = small + a, f->cx = 0.5f - a * 0.1f, f->cy = 0.5f + a * 0.12f; };
    for (int how = 0; how < 3; how++) {
        bool moving = how == 1;
        zoom = moving ? 0.03f : 0, small = how == 2 ? 0.55f : 1;
        lay(&early, 1, 60, 1, dive);
        Pixels a = still(0.4, W, H);
        lay(&late, 1, 60, 1, dive);
        Pixels b = still(0.4, W, H);
        // The text higher up is stored a little differently in every picture of the film.
        int most = 0, from = H * (double[]) { 0.77, 0.83, 0.65 }[how];
        for (int y = from; y < H; y++) for (int x = 0; x < W; x++) most = MAX(most, apart(px(a, x, y), px(b, x, y)));
        check(most <= 2, @"%s, nothing in or around it tells what is under it (differs by %d)", (const char *[]) { "at rest", "in full motion", "side by side" }[how], most);
        free(a.at);
        free(b.at);
    }

    // It fades outside of its span, over a fifth of a second of the video at any speed.
    s.motion_blur = 0;
    lens_style(&s);
    lens_veils(&hide, 1);
    for (int fast = 0; fast < 2; fast++) {
        Cut c = { 0, 2, fast ? 2 : 1 };
        lay(&c, 1, 60, 1, NULL);
        double from = 0.5 / c.speed, to = 1.5 / c.speed;
        int shows[4];
        double t[] = { from - 0.22, from - 0.1, to + 0.1, to + 0.22 };
        for (int i = 0; i < 4; i++) {
            Pixels p = still(t[i], W, H);
            // The first square is black in every frame of this span.
            shows[i] = px(p, (NUMBER_X + SIDE / 2) * S, (NUMBER_Y + SIDE / 2) * S).g;
            free(p.at);
        }
        check(shows[0] < 6 && shows[1] > 40 && shows[1] < 215 && abs(shows[1] - shows[2]) < 25 && shows[3] < 6, @"at speed %.0f it comes and goes within 0.2 s (%d, %d, %d, %d)", c.speed, shows[0], shows[1], shows[2], shows[3]);
    }

    // A light around the green patch.
    const Patch green = patches[2], red = patches[1];
    Veil lamps[] = { { 0, 2, green.x / 2560.0f, PATCH_Y / 1600.0f, PATCH / 2560.0f, PATCH / 1600.0f, 1 }, { 1, 2, red.x / 2560.0f, PATCH_Y / 1600.0f, PATCH / 2560.0f, PATCH / 1600.0f, 1 } };
    lens_veils(lamps, 2);
    lay(&early, 1, 60, 1, NULL);
    Pixels p = still(0.5, W, H);
    int in = 0;
    for (int k = 0; k < 4; k++) in = MAX(in, apart(px(p, (green.x + (k & 1 ? PATCH - 8 : 8)) * S, (PATCH_Y + (k & 2 ? PATCH - 8 : 8)) * S), (RGB) { 0x20, 0xA0, 0x60 }));
    RGB paper = px(p, W - 20, H - 20);
    check(in <= 2 && paper.g > 115 && paper.g < 175, @"a light keeps its box as it is (off by %d) and dims the rest from 244 to %d", in, paper.g);
    int last = 0, jump = 0, back = 0;
    for (int y = PATCH_Y * S - 60; y < PATCH_Y * S - 2; y++) {
        int g = px(p, (green.x + PATCH / 2) * S, y).g;
        if (last) jump = MAX(jump, g - last), back = MAX(back, last - g);
        last = g;
    }
    check(jump <= 9 && back <= 1 && last > 235, @"its edge is soft (steps of %d at most)", jump);
    free(p.at);
    p = still(0.9, W, H);
    in = apart(px(p, (green.x + PATCH / 2) * S, (PATCH_Y + PATCH / 2) * S), (RGB) { 0x20, 0xA0, 0x60 });
    int second = px(p, (red.x + PATCH / 2) * S, (PATCH_Y + PATCH / 2) * S).r;
    check(in <= 2 && second > 140 && second < 0xE0 - 5, @"a second one lights up beside it and takes nothing from it");
    free(p.at);
    lens_veils(NULL, 0);
}

// Hands over texts that each have their own words.
static void loupe(void) {
    const int W = 1920, H = 1200;
    Cut all = { 0, 6, 1 };
    lens_style(&(Style[]) { bare() }[0]);
    lens_veils(NULL, 0);

    // Everything in it is what a view at twice the zoom shows, pixel for pixel.
    const struct { const char *how; float x, y, w, h, zoom, cx, cy; } cases[] = {
        { "at rest", 0.3f, 0.42f, 0.3f, 0.1f, 1, 0.5f, 0.5f },
        { "in a corner", 0, 0, 0.2f, 0.24f, 1, 0.5f, 0.5f },
        { "zoomed in", 0.4f, 0.45f, 0.2f, 0.12f, 1.5f, 0.48f, 0.42f },
        { "side by side", 0.5f, 0.42f, 0.5f, 0.2f, 0.6f, 0.7f, 0.5f },
    };
    for (size_t i = 0; i < sizeof cases / sizeof *cases; i++) {
        typeof(cases[0]) c = cases[i];
        void (^view)(float, float, float) = ^(float zoom, float cx, float cy) {
            lay(&all, 1, 60, 1, ^(Frame *f, uint32_t k) { f->zoom = zoom, f->cx = cx, f->cy = cy, f->cur_alpha = 1, f->cur_x = c.x + 0.6f * c.w, f->cur_y = c.y + 0.4f * c.h; });
        };
        // It keeps a little away from the edge of the canvas, unless it would no longer lie over its box.
        double (^put)(double, double, double) = ^(double at, double reach, double off) { return fmin(fmax(fmin(fmax(at, reach + off), 1 - reach - off), at - reach / 2), at + reach / 2); };
        double mx = c.x + c.w / 2, my = c.y + c.h / 2, reach_x = c.w * c.zoom, reach_y = c.h * c.zoom;
        double x = put((mx - c.cx) * c.zoom + 0.5, reach_x, 24.0 / W), y = put((my - c.cy) * c.zoom + 0.5, reach_y, 24.0 / H);
        view(c.zoom, c.cx, c.cy);
        Pixels before = still(3, W, H);
        lens_veils(&(Veil) { 2, 4, c.x, c.y, c.w, c.h, 2 }, 1);
        Pixels in = still(3, W, H);
        lens_veils(NULL, 0);
        view(2 * c.zoom, mx - (x - 0.5) / (2 * c.zoom), my - (y - 0.5) / (2 * c.zoom));
        Pixels near = still(3, W, H);
        int worst = 0, far = 0, grew = 0;
        double left = (x - reach_x) * W, right = (x + reach_x) * W, top = (y - reach_y) * H, bottom = (y + reach_y) * H;
        for (int v = 0; v < H; v++) for (int u = 0; u < W; u++) {
            double inside = fmin(fmin(u - left, right - u), fmin(v - top, bottom - v));
            if (inside > 10) worst = MAX(worst, apart(px(in, u, v), px(near, u, v))), grew += apart(px(in, u, v), px(before, u, v)) > 20;
            if (inside < -160) far = MAX(far, apart(px(in, u, v), px(before, u, v)));
        }
        check(worst <= 1 && far <= 2 && grew > 5000, @"%s a loupe shows its box twice as large, all of it on the canvas, and changes nothing far from it (off by %d and %d)", c.how, worst, far);
        free(before.at), free(in.at), free(near.at);
    }

    // The green patch grows out of itself before the span and is itself again after it.
    const Patch green = patches[2];
    Veil over = { 2, 4, green.x / 2560.0f, PATCH_Y / 1600.0f, PATCH / 2560.0f, PATCH / 1600.0f, 2 };
    lens_veils(&over, 1);
    for (int fast = 0; fast < 2; fast++) {
        Cut c = { 0, 6, fast ? 2 : 1 };
        lay(&c, 1, 60, 1, NULL);
        const double at[] = { -0.5, -0.4, -0.3, -0.2, -0.1, 0 };
        int wide[2][6], falls = 0;
        for (int back = 0; back < 2; back++) for (int i = 0; i < 6; i++) {
            Pixels p = still(back ? 4 / c.speed - at[i] : 2 / c.speed + at[i], W, H);
            wide[back][i] = 0;
            for (int x = 0; x < W; x++) wide[back][i] += apart(px(p, x, (PATCH_Y + PATCH / 2) * H / 1600.0), (RGB) { 0x20, 0xA0, 0x60 }) < 12;
            if (i) falls += wide[back][i] < wide[back][i - 1];
            free(p.at);
        }
        check(!falls && abs(wide[0][0] - 150) <= 2 && abs(wide[0][5] - 296) <= 4 && wide[0][5] == wide[1][5] && wide[0][2] > 160 && wide[0][4] > 280 && abs(wide[1][0] - 150) <= 2 && wide[1][4] < 290 && wide[1][4] > 160,
            @"at speed %.0f it grows out of its box and goes back into it (%d, %d, %d, %d pixels wide, then %d, %d, %d)", c.speed, wide[0][0], wide[0][2], wide[0][4], wide[0][5], wide[1][4], wide[1][3], wide[1][0]);
    }

    // As large as there is room, and nothing at all once the box fills the view.
    lay(&all, 1, 60, 1, NULL);
    lens_veils(&(Veil) { 2, 4, 0, 0, 1, 1, 2 }, 1);
    Pixels full = still(3, W, H);
    lens_veils(NULL, 0);
    Pixels none = still(3, W, H);
    check(psnr(full, none) == 99, @"over the whole picture it changes nothing (%.0f dB)", psnr(full, none));
    free(full.at), free(none.at);

    // What is hidden stays hidden in it.
    Cut early = { 0, 2, 1 }, late = { 7.3, 9.3, 1 };
    Veil secret = { 0, 12, (NUMBER_X - 10) / 2560.0f, (NUMBER_Y - 10) / 1600.0f, (SIDE * BITS + 20) / 2560.0f, (SIDE + 20) / 1600.0f, 0 };
    lens_veils((Veil[]) { secret, { 0, 12, secret.x, secret.y, 0.2f, secret.h, 2 } }, 2);
    lay(&early, 1, 60, 1, NULL);
    Pixels a = still(0.4, W, H);
    lay(&late, 1, 60, 1, NULL);
    Pixels b = still(0.4, W, H);
    int most = 0;
    // The text higher up is stored a little differently in every picture of the film.
    for (int y = 0.77 * H; y < H; y++) for (int x = 0; x < W; x++) most = MAX(most, apart(px(a, x, y), px(b, x, y)));
    check(most <= 2, @"what is hidden is hidden in the loupe as well (differs by %d)", most);
    free(a.at), free(b.at);

    // Small text in a small video: how much darker than the paper its strokes come out.
    lay(&all, 1, 60, 1, NULL);
    double ink[2];
    for (int with = 0; with < 2; with++) {
        lens_veils(&(Veil) { 2, 4, 190 / 2560.0f, 680 / 1600.0f, 960 / 2560.0f, 48 / 1600.0f, 2 }, with);
        Pixels p = still(3, 960, 600);
        int middle = (680 + 24) * 0.375, tall = with ? 14 : 7, count[256] = {}, n = 0, seen = 0, level = 0;
        for (int y = middle - tall; y < middle + tall; y++) for (int x = 90; x < 400; x++) count[px(p, x, y).g]++, n++;
        while ((seen += count[level]) < n / 20) level++;
        ink[with] = level;
        free(p.at);
    }
    check(ink[1] < 0.6 * ink[0], @"small text reads better: its strokes are at %.0f of 255 instead of %.0f, on paper at 244", ink[1], ink[0]);
    lens_veils(NULL, 0);
}

// Without `spoken` no word lights up. Otherwise each takes that long, from the start of its text on.
static void speak(const Text *list, NSArray<NSString *> *words, double spoken) {
    NSMutableData *bytes = [NSMutableData data], *all = [NSMutableData data], *beats = [NSMutableData data];
    for (NSUInteger i = 0; i < words.count; i++) {
        NSData *d = [words[i] dataUsingEncoding:NSUTF8StringEncoding];
        Text t = list[i];
        t.from = (uint32_t)bytes.length, t.len = (uint32_t)d.length;
        [all appendBytes:&t length:sizeof t];
        const char *c = d.bytes;
        double at = t.a;
        for (uint32_t j = 0; spoken > 0 && j < d.length; j++) {
            if (c[j] == ' ' || c[j] == '\n' || (j > 0 && c[j - 1] != ' ' && c[j - 1] != '\n')) continue;
            [beats appendBytes:&(Beat) { at, t.from + j, 0 } length:sizeof(Beat)];
            at += spoken;
        }
        [bytes appendData:d];
    }
    lens_labels(all.bytes, words.count, beats.bytes, beats.length / sizeof(Beat), bytes.bytes, bytes.length);
}

static void say(const Text *list, NSArray<NSString *> *words) { speak(list, words, 0); }

// The part of the picture that is not the same in both, as left, top, right and bottom.
static CGRect changed(Pixels a, Pixels b) {
    int x0 = a.w, y0 = a.h, x1 = 0, y1 = 0;
    for (int y = 0; y < a.h; y++) for (int x = 0; x < a.w; x++) if (apart(px(a, x, y), px(b, x, y)) > 40) x0 = MIN(x0, x), y0 = MIN(y0, y), x1 = MAX(x1, x + 1), y1 = MAX(y1, y + 1);
    return x1 > x0 ? CGRectMake(x0, y0, x1 - x0, y1 - y0) : CGRectZero;
}

// Where `words` are drawn at output second `t`.
static CGRect drawn(double t, uint32_t w, uint32_t h, const Text *list, NSArray<NSString *> *words) {
    say(list, words);
    Pixels with = still(t, w, h);
    lens_labels(NULL, 0, NULL, 0, NULL, 0);
    Pixels without = still(t, w, h);
    CGRect r = changed(with, without);
    free(with.at);
    free(without.at);
    return r;
}

static void texts(void) {
    const int W = 1920, H = 1200;
    Cut all = { 0, 4, 1 };
    Style s = bare();
    s.card = (blood_f32x4) { 0.1f, 0.1f, 0.8f, 0.8f };
    s.bg0 = rgb(0xF0F0F0);
    lens_style(&s);
    __block float zoom = 1, cam = 0, cam_x = 0.85f;
    void (^shape)(Frame *, uint32_t) = ^(Frame *f, uint32_t i) { f->zoom = zoom, f->cam_alpha = cam > 0, f->cam_h = cam, f->cam_w = cam * H / W, f->cam_x = cam_x, f->cam_y = 0.95f - cam / 2, f->cam_r = 0.05f; };
    lay(&all, 1, 60, 1, shape);

    const Text one = { .a = 1, .b = 2, .kind = 0 }, key = { .a = 1, .b = 2, .kind = 1 };
    NSString *brief = @"So that is it.", *full = @"A spring lands where it was sent, at any frame rate, and that is what makes it feel right.";
    CGRect small = drawn(1.5, W, H, &one, @[ brief ]), big = drawn(1.5, W, H, &one, @[ full ]);
    check(fabs(CGRectGetMidX(small) - W / 2.0) <= 1 && fabs(CGRectGetMidX(big) - W / 2.0) <= 1 && CGRectGetMaxY(small) == CGRectGetMaxY(big) && CGRectGetMaxY(big) < H, @"a caption stands in the middle at the bottom");
    double line = big.size.height - small.size.height;
    check(line > 0.045 * H && line < 0.065 * H && big.size.width < 0.6 * W, @"a long one takes a second line (%.0f and %.0f pixels high, %.0f wide)", small.size.height, big.size.height, big.size.width);
    NSMutableString *endless = [NSMutableString string];
    for (int i = 0; i < 12; i++) [endless appendString:full];
    CGRect cut = drawn(1.5, W, H, &one, @[ endless ]), given = drawn(1.5, W, H, &one, @[ @"One\ntwo" ]);
    check(cut.size.height <= big.size.height && cut.size.width < 0.65 * W && given.size.height == big.size.height && given.size.width < small.size.width, @"never more than two lines, broken where it was asked for");
    CGRect tall = drawn(1.5, 1080, 1920, &one, @[ full ]);
    check(tall.size.width < 0.9 * 1080 && tall.size.width > 0.6 * 1080 && tall.size.height < 0.09 * 1920, @"it fits a tall video (%.0f by %.0f of 1080 by 1920)", tall.size.width, tall.size.height);

    // The plate lets a tenth of what is under it through.
    int off = 0;
    say(&one, @[ full ]);
    Pixels rest = still(1.5, W, H);
    zoom = 2.5f;
    lay(&all, 1, 60, 1, shape);
    Pixels near = still(1.5, W, H);
    for (int y = big.origin.y + 2; y < CGRectGetMaxY(big) - 2; y++) for (int x = big.origin.x + 24; x < CGRectGetMaxX(big) - 24; x++) off = MAX(off, apart(px(rest, x, y), px(near, x, y)));
    check(off <= 26, @"a zoom leaves it as it is (differs by %d)", off);
    free(rest.at);
    free(near.at);
    zoom = 1;
    lay(&all, 1, 60, 1, shape);

    // How dark its plate is, left of the first letter, tells how much of it there is.
    double px0 = small.origin.x + 10, py0 = CGRectGetMidY(small);
    for (int fast = 0; fast < 2; fast++) {
        Cut c = { 0, 4, fast ? 2 : 1 };
        lay(&c, 1, 60, 1, shape);
        say(&one, @[ brief ]);
        double from = 1 / c.speed, to = 2 / c.speed, t[] = { from - 0.02, from + 0.065, from + 0.15, to - 0.02, to + 0.065, to + 0.16 };
        int g[6];
        for (int i = 0; i < 6; i++) {
            Pixels p = still(t[i], W, H);
            g[i] = px(p, px0, py0).g;
            free(p.at);
        }
        check(g[0] > 230 && g[1] > 80 && g[1] < 190 && g[2] < 45 && g[3] < 45 && g[4] > 80 && g[4] < 190 && g[5] > 230, @"at speed %.0f it comes and goes in 0.15 s (%d %d %d, %d %d %d)", c.speed, g[0], g[1], g[2], g[3], g[4], g[5]);
    }
    lay(&all, 1, 60, 1, shape);
    CGRect rising = drawn(1.065, W, H, &one, @[ brief ]);
    check(rising.origin.y > small.origin.y + 2 && rising.origin.y < small.origin.y + 0.02 * H, @"it rises a little as it comes (%.0f pixels to go)", rising.origin.y - small.origin.y);

    for (int apart = 0; apart < 3; apart++) {
        Text pair[] = { { .a = 0.5, .b = 1, .kind = 0 }, { .a = 1 + (double[]) { 0, 0.25, 0.7 }[apart], .b = 2.5, .kind = 0 } };
        say(pair, @[ brief, @"And this is the next one." ]);
        int lightest = 0;
        for (double t = 0.95; t < pair[1].a + 0.2; t += 1 / 60.0) {
            Pixels p = still(t, W / 2, H / 2);
            lightest = MAX(lightest, px(p, px0 / 2, py0 / 2).g);
            free(p.at);
        }
        if (apart < 2) check(lightest < 45, @"%s, the plate does not blink (%d at most)", apart ? "with a short gap" : "one right after the other", lightest);
        else check(lightest > 230, @"with a long gap it goes and comes back (%d)", lightest);
    }

    CGRect two = drawn(1.5, W, H, &key, @[ @"⌘K" ]), three = drawn(1.5, W, H, &key, @[ @"⇧⌘K" ]), four = drawn(1.5, W, H, &key, @[ @"⌃⇧⌘K" ]);
    check(fabs(four.size.width - three.size.width - (three.size.width - two.size.width)) <= 1 && three.size.width - two.size.width > two.size.height, @"each key has a cap of its own (%.0f, %.0f and %.0f wide)", two.size.width, three.size.width, four.size.width);
    check(fabs(CGRectGetMidX(two) - W / 2.0) <= 1 && two.size.height > 0.07 * H && two.size.height < 0.1 * H, @"keys stand in the middle, %.0f pixels high", two.size.height);
    Text both[] = { one, key };
    CGRect stack = drawn(1.5, W, H, both, @[ full, @"⌘K" ]);
    double above = big.origin.y - stack.origin.y - two.size.height;
    check(CGRectGetMaxY(stack) == CGRectGetMaxY(big) && above > 0 && above < 0.04 * H, @"they stand above a caption (%.0f pixels apart)", above);

    // The camera at rest, large in either corner, so large that nothing is left beside it, and in a tall video.
    const struct { float cam, x; int w, h; } places[] = { { 0.24f, 0.88f, W, H }, { 0.45f, 0.82f, W, H }, { 0.45f, 0.18f, W, H }, { 0.35f, 0.6f, W, H }, { 0.2f, 0.7f, 1080, 1920 } };
    int hit = 0;
    for (size_t i = 0; i < sizeof places / sizeof *places; i++) {
        cam = places[i].cam, cam_x = places[i].x;
        lay(&all, 1, 60, 1, shape);
        CGRect bubble = CGRectMake((cam_x - cam * H / W / 2) * places[i].w, (0.95 - cam) * places[i].h, cam * H / W * places[i].w, cam * places[i].h);
        CGRect r = drawn(1.5, places[i].w, places[i].h, both, @[ full, @"⌘K" ]);
        hit += CGRectIntersectsRect(r, bubble) || r.size.width < 0.3 * places[i].w || r.origin.x < 0 || CGRectGetMaxX(r) > places[i].w;
    }
    check(hit == 0, @"nothing is written over or under the camera, wherever it is (%d of 5)", hit);
}

static Style full_style(void) {
    Style s = bare();
    s.card = (blood_f32x4) { 0.07f, 0.0889f, 0.86f, 0.8222f };
    s.aspect = 16 / 9.0f;
    s.bg_kind = BG_MESH;
    s.bg0 = rgb(0x12060A), s.bg1 = rgb(0x7A0F1E), s.bg2 = rgb(0xE5304A), s.bg3 = rgb(0xFF7A59), s.bg4 = rgb(0x2B0B2E);
    s.bg_seed = 0.3f;
    s.radius = 0.02f, s.shadow = 0.6f, s.motion_blur = 0.5f, s.cur_pt = 2 / 900.0f;
    s.ring = 1, s.ring_rgba = rgb(0xFFFFFF);
    s.cam_uv = (blood_f32x4) { 1, 0, 0, 1 }, s.cam_shadow = 0.5f, s.cam_squircle = 1;
    return s;
}

static void full_shape(Frame *f, uint32_t i) {
    float a = fmaxf(0, fminf(1, (i - 40.0f) / 40));
    a = a * a * (3 - 2 * a);
    f->zoom = 1 + a, f->cx = 0.5f - 0.1f * a, f->cy = 0.5f - 0.12f * a;
    f->cur_x = 0.3f + 0.2f * sinf(i / 30.0f), f->cur_y = 0.4f, f->cur_alpha = 1, f->shape = 7;
    f->ring_x = 0.4f, f->ring_y = 0.4f, f->ring_t = fminf(1, i % 60 / 30.0f);
    f->cam_x = 0.87f, f->cam_y = 0.82f, f->cam_h = 0.22f, f->cam_w = 0.22f / 1.7778f, f->cam_r = 0.05f, f->cam_alpha = 1;
}

static void preview(void) {
    const uint32_t W = 1600, H = 900;
    Style s = full_style();
    lens_style(&s);
    lay(edited, 3, 60, 0, ^(Frame *f, uint32_t i) { full_shape(f, i); });
    double times[] = { 0.4, 1, 2.2, 4.5 };
    double least = 99;
    for (int i = 0; i < 4; i++) {
        lens_seek(times[i]);
        Pixels a = keep_newest(W, H), b = still(times[i], W, H);
        least = fmin(least, a.at ? psnr(a, b) : 0);
        free(a.at);
        free(b.at);
    }
    check(least > 60, @"preview and still show the same picture (PSNR %.1f dB)", least);

    uint64_t any = 0;
    for (int i = 0; i < 20; i++) any |= lens_preview(W, H), usleep(2000);
    check(any == 0, @"a preview with nothing new is 0");

    s.radius = 0.08f;
    double t0 = clock_now();
    lens_style(&s);
    while (!lens_preview(W, H) && clock_now() - t0 < 1) usleep(500);
    double took = clock_now() - t0;
    check(took < 0.03, @"a slider's change is redrawn in %.1f ms", took * 1000);
    Pixels p = keep_newest(800, 450);
    check(p.w == 800 && p.h == 450, @"a new size is redrawn at once");
    free(p.at);

    // Scrubbing: asks for 40 places in a row, gets the last one.
    s = bare();
    lens_style(&s);
    Cut all = { 0, 10, 1 };
    lay(&all, 1, 60, 0, NULL);
    for (int i = 0; i < 40; i++) {
        lens_seek(fmod(i * 3.7, 9.9));
        lens_preview(1280, 800);
        usleep(3000);
    }
    lens_seek(7.25);
    t0 = clock_now();
    p = keep_newest(1280, 800);
    check(number_in(p) == 435, @"scrubbing ends on the exact frame, 435 (is %d)", number_in(p));
    free(p.at);
}

// Catches the player the lens makes, to compare its clock with the lens's. It never makes a sound: these run
// while somebody sleeps beside the Mac.
static AVPlayer *caught;
static bool hushed; // Whether the lens had it muted.
static void (*set_rate)(id, SEL, float, CMTime, CMTime);
static void catch_rate(AVPlayer *p, SEL s, float rate, CMTime t, CMTime host) {
    if (p != caught) hushed = p.muted;
    caught = p;
    p.muted = YES;
    set_rate(p, s, rate, t, host);
}

static void playing(void) {
    Style s = bare();
    lens_style(&s);
    lay(edited, 3, 60, 0, NULL);
    lens_seek(0.5);
    free(keep_newest(1280, 800).at);
    double t0 = clock_now();
    lens_play(true);
    Play p = {};
    while (lens_player(&p), p.at <= 0.5 && clock_now() - t0 < 2) lens_preview(1280, 800), spin(0.002, NULL);
    double lag = clock_now() - t0;
    check(lag < 0.25, @"playing starts %.0f ms after it is asked for", lag * 1000);

    int shown = 0, wrong = 0;
    double worst = 0, start = clock_now(), at0 = p.at, longest = 0, last_new = clock_now(), slowest = 0;
    while (lens_player(&p), p.playing && clock_now() - start < 10) {
        double a = clock_now();
        uint64_t b = lens_preview(1280, 800);
        slowest = fmax(slowest, clock_now() - a);
        if (b) {
            Pixels q = pixels_copy((CVPixelBufferRef)b);
            int n = number_in(q);
            free(q.at);
            // Any frame of the last three moments will do.
            bool near = false;
            for (int k = -2; k < 5; k++) near |= n == (int)floor(source_at(edited, 3, floor(fmax(p.at * 60 - k + 1, 0)) / 60) * FPS + 1e-3);
            wrong += !near;
            shown++;
            longest = fmax(longest, clock_now() - last_new);
            last_new = clock_now();
        }
        if (caught && p.at < 5.8) worst = fmax(worst, fabs(CMTimeGetSeconds(caught.currentTime) - ({ Play q; lens_player(&q); q.at; })));
        spin(0.004, NULL);
    }
    double wall = clock_now() - start;
    check(fabs(wall - (6 - at0)) < 0.05, @"it plays at the right pace (%.2f s of film in %.2f s)", 6 - at0, wall);
    check(p.at == 6 && !p.playing, @"and stops at the end (%.3f)", p.at);
    check(shown > 0.95 * 60 * wall && wrong == 0, @"%d pictures in %.1f s, %d of them wrong, longest gap %.0f ms", shown, wall, wrong, longest * 1000);
    check(hushed, @"a script plays it without a sound");
    check(caught && worst < 0.03, @"sound and picture stay within %.0f ms", worst * 1000);
    check(slowest < 0.008, @"no preview call holds the main thread for more than %.1f ms", slowest * 1000);
}

// Faster, and backwards. Each picture tells which one it is.
static void winding(void) {
    Style s = bare();
    lens_style(&s);
    lay(&(Cut) { 0, 11, 1 }, 1, 60, 1, NULL);
    const float rates[] = { 2, 4, 8, 16, -1, -2, -4, -8, -16 };
    for (int i = 0; i < 9; i++) {
        double rate = rates[i], from = rate > 0 ? 0.5 : 10.5;
        lens_seek(from);
        free(keep_newest(1280, 800).at);
        lens_play(1);
        spin(0.3, NULL);
        lens_play(rate);
        Play p;
        lens_player(&p);
        double start = clock_now(), at0 = p.at, worst = 0;
        int shown = 0, wrong = 0, last = -1;
        // At 16x the film is over after two thirds of a second.
        while (lens_player(&p), p.playing && clock_now() - start < fmin(1, 8 / fabs(rate))) {
            uint64_t b = lens_preview(1280, 800);
            if (b) {
                Pixels q = pixels_copy((CVPixelBufferRef)b);
                int n = number_in(q);
                free(q.at);
                wrong += last >= 0 && (n - last) * rate < 0;
                worst = fmax(worst, fabs(n / (double)FPS - p.at) / fabs(rate));
                last = n;
                shown++;
            }
            spin(0.004, NULL);
        }
        double wall = clock_now() - start;
        check(fabs((p.at - at0) / wall - rate) < 0.05 * fabs(rate) && shown > 0.9 * 60 * wall && wrong == 0 && worst < 0.2,
              @"at %gx it runs %.2f s a second, shows %.0f pictures, %d in the wrong order, and is %.0f ms behind at most", rate, (p.at - at0) / wall, shown / wall, wrong, worst * 1000);
        if (i == 0) check(caught.rate == 0, @"without a sound");
        lens_play(0);
    }
    lens_seek(0.5);
    lens_play(-4);
    Play p;
    bool ends = spin(1, ^bool { Play q; lens_player(&q); return !q.playing; });
    lens_player(&p);
    check(ends && p.at == 0, @"backwards ends at the start (%.3f)", p.at);
    lens_seek(10.5);
    lens_play(8);
    ends = spin(1, ^bool { Play q; lens_player(&q); return !q.playing; });
    lens_player(&p);
    check(ends && p.at == 11, @"forwards ends at the end (%.3f)", p.at);
}

static double nearest(NSArray<NSNumber *> *list, double t) {
    double best = INFINITY;
    for (NSNumber *n in list) best = fmin(best, fabs(n.doubleValue - t));
    return best;
}

static void exports(void) {
    const char *names[] = { "HEVC", "H.264", "ProRes" };
    // Pictures first, so every frame can be read.
    for (uint32_t codec = HEVC; codec <= PRORES; codec++) {
        Style s = bare();
        lens_style(&s);
        lay(edited, 3, 60, 1, NULL);
        NSString *path = in_folder(codec == PRORES ? @"out.mov" : @"out.mp4");
        Job j;
        export_to(path, (Export) { 1280, 800, 60, codec, 0.7f }, &j);
        check(j.phase == DONE && j.progress == 1 && j.bytes > 0, @"%s: done, %.1f MB %@", names[codec], j.bytes / 1e6, j.phase == DONE ? @"" : last_error());
        if (j.phase != DONE) continue;
        __block int frames = 0, wrong = 0, worst = 0;
        read_film(path, ^(CVPixelBufferRef b, double t) {
            Pixels p = pixels_copy(b);
            int want = (int)floor(source_at(edited, 3, frames / 60.0) * FPS + 1e-3);
            wrong += number_in(p) != want || fabs(t - frames / 60.0) > 1e-3;
            if (frames == 30) for (size_t i = 0; i < sizeof patches / sizeof *patches; i++) {
                uint32_t c = patches[i].rgb;
                worst = MAX(worst, apart(px(p, (patches[i].x + 100) / 2, 200), (RGB) { c >> 16, c >> 8 & 255, c & 255 }));
            }
            frames++;
            free(p.at);
        });
        check(frames == 360 && wrong == 0, @"%s: %d frames, %d show the wrong moment", names[codec], frames, wrong);
        check(worst <= 3, @"%s: colours survive (worst channel off by %d)", names[codec], worst);

        AVURLAsset *a = [AVURLAsset assetWithURL:[NSURL fileURLWithPath:path]];
        AVAssetTrack *v = [a tracksWithMediaType:AVMediaTypeVideo].firstObject;
        CMFormatDescriptionRef f = (__bridge CMFormatDescriptionRef)v.formatDescriptions.firstObject;
        NSDictionary *ext = (__bridge NSDictionary *)CMFormatDescriptionGetExtensions(f);
        FourCharCode type = CMFormatDescriptionGetMediaSubType(f), wanted = (FourCharCode[]) { 'hvc1', 'avc1', 'apch' }[codec];
        check(type == wanted && [ext[(id)kCVImageBufferColorPrimariesKey] isEqual:(id)kCVImageBufferColorPrimaries_ITU_R_709_2]
              && [ext[(id)kCVImageBufferTransferFunctionKey] isEqual:(id)kCVImageBufferTransferFunction_sRGB] && [ext[(id)kCVImageBufferYCbCrMatrixKey] isEqual:(id)kCVImageBufferYCbCrMatrix_ITU_R_709_2],
              @"%s: right codec, tagged 709 / sRGB / 709", names[codec]);
        check(fabs(CMTimeGetSeconds(a.duration) - 6) < 0.05, @"%s: %.3f s long", names[codec], CMTimeGetSeconds(a.duration));
        if (codec != PRORES) {
            NSData *head = [NSData dataWithContentsOfFile:path];
            NSRange moov = [head rangeOfData:[@"moov" dataUsingEncoding:4] options:0 range:NSMakeRange(0, head.length)], mdat = [head rangeOfData:[@"mdat" dataUsingEncoding:4] options:0 range:NSMakeRange(0, head.length)];
            check(moov.location < mdat.location, @"%s: starts playing before it is all there", names[codec]);
        }

        // Beeps of the first track are on source seconds 2, 6, 7, 8, 4 and of the second on 1.5, 2.5,
        // 5.5, 6.5, 7.5, 8.5, 3.5. The spectral stretcher smears a beep by up to a few hundredths.
        NSArray *high = beeps_in(path, 1000), *low = beeps_in(path, 440);
        double off = 0;
        for (NSNumber *t in @[ @1, @2.5, @3, @3.5, @5 ]) off = fmax(off, nearest(high, t.doubleValue));
        for (NSNumber *t in @[ @0.5, @1.5, @2.25, @2.75, @3.25, @3.75 ]) off = fmax(off, nearest(low, t.doubleValue));
        check(off < 0.04, @"%s: every beep is where the cuts put it, within %.0f ms", names[codec], off * 1000);
    }

    // And the whole look against a still, with the encoder's loss as the only difference.
    Style s = full_style();
    lens_style(&s);
    lay(edited, 3, 60, 0, ^(Frame *f, uint32_t i) { full_shape(f, i); });
    Job j;
    NSString *path = in_folder(@"look.mov");
    export_to(path, (Export) { 1600, 900, 60, PRORES, 1 }, &j);
    __block int i = 0;
    __block double least = 99;
    read_film(path, ^(CVPixelBufferRef b, double t) {
        if (i % 30 == 20) {
            Pixels a = pixels_copy(b), c = still(i / 60.0, 1600, 900);
            least = fmin(least, psnr(a, c));
            free(a.at);
            free(c.at);
        }
        i++;
    });
    check(least > 38, @"export and still match at the same moments (PSNR %.1f dB at worst)", least);
    check([beeps_in(path, 1000) count] == 0, @"volume 0 is silent");
}

static void gif(void) {
    Style s = bare();
    lens_style(&s);
    Cut some = { 1, 4, 1 };
    lay(&some, 1, 60, 1, NULL);
    NSString *path = in_folder(@"out.gif");
    Job j;
    export_to(path, (Export) { 960, 600, 60, GIF, 0.7f }, &j);
    CGImageSourceRef f = CGImageSourceCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path], NULL);
    size_t n = f ? CGImageSourceGetCount(f) : 0;
    double sum = 0;
    int wrong = 0;
    for (size_t i = 0; i < n; i++) {
        NSDictionary *d = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(f, i, NULL));
        Pixels p = pixels_load(path, i);
        wrong += number_in(p) != (int)floor((1 + round(sum * 25) / 25) * FPS + 1e-3);
        sum += [d[(id)kCGImagePropertyGIFDictionary][(id)kCGImagePropertyGIFUnclampedDelayTime] doubleValue];
        free(p.at);
    }
    if (f) CFRelease(f);
    check(j.phase == DONE && n == 75 && fabs(sum - 3) < 0.02 && wrong == 0, @"GIF: %zu frames, %.2f s, %d wrong, %.2f MB", n, sum, wrong, j.bytes / 1e6);
    Pixels p = pixels_load(path, 10);
    int worst = 0;
    for (size_t i = 0; p.at && i < sizeof patches / sizeof *patches; i++) {
        // The mean of a patch: dithering is allowed to mix.
        double r = 0, g = 0, b = 0;
        for (int y = 0; y < 32; y++) for (int x = 0; x < 32; x++) {
            RGB c = px(p, (patches[i].x + 60) * 0.375 + x, (PATCH_Y + 60) * 0.375 + y);
            r += c.r, g += c.g, b += c.b;
        }
        uint32_t c = patches[i].rgb;
        worst = MAX(worst, apart((RGB) { r / 1024, g / 1024, b / 1024 }, (RGB) { c >> 16, c >> 8 & 255, c & 255 }));
    }
    check(worst <= 6, @"GIF: colours are close (worst channel off by %d)", worst);
    free(p.at);
}

static NSArray *listing(void) { return [NSFileManager.defaultManager contentsOfDirectoryAtPath:folder error:NULL]; }

static void trouble(void) {
    Style s = full_style();
    lens_style(&s);
    lay(edited, 3, 60, 1, ^(Frame *f, uint32_t i) { full_shape(f, i); });
    NSArray *before = listing();
    for (uint32_t codec = HEVC; codec <= GIF; codec += 3) {
        NSString *path = in_folder(@"cancelled.mp4");
        Export e = { 3840, 2160, 60, codec, 1 };
        begin_export(&e, path);
        spin(20, ^bool { Job j; lens_job(&j); return j.progress > 0.02; });
        // Bloodshot may be killed at any moment, and nobody would find what it left.
        check([listing() isEqual:before], @"while it is being made nothing lies beside it");
        double t0 = clock_now();
        lens_export_cancel();
        spin(10, ^bool { Job j; lens_job(&j); return j.phase == IDLE; });
        double took = clock_now() - t0;
        NSMutableArray *left = [listing() mutableCopy];
        [left removeObjectsInArray:before];
        check(took < 0.5 && left.count == 0 && !on_bench(), @"a cancelled %s is gone in %.0f ms and leaves nothing%@", codec == GIF ? "GIF" : "film", took * 1000, [left componentsJoinedByString:@", "]);
    }
    Job j;
    // The film is still being taken apart when the next one is asked for.
    begin_export(&(Export) { 3840, 2160, 60, HEVC, 1 }, in_folder(@"cancelled.mp4"));
    spin(20, ^bool { Job k; lens_job(&k); return k.progress > 0.02; });
    lens_export_cancel();
    double asked = clock_now();
    begin_export(&(Export) { 640, 400, 60, HEVC, 0.5f }, in_folder(@"again.mp4"));
    asked = clock_now() - asked;
    spin(60, ^bool { Job k; lens_job(&k); return k.phase == DONE || k.phase == FAILED; });
    lens_job(&j);
    check(j.phase == DONE && asked < 0.02, @"an export right after a cancelled one is made, and asking for it takes %.1f ms %@", asked * 1000, last_error());
    Cut blink = { 1, 1.01, 1 };
    lay(&blink, 1, 60, 1, NULL);
    for (uint32_t codec = HEVC; codec <= GIF; codec += 3) {
        NSString *path = in_folder(codec == GIF ? @"blink.gif" : @"blink.mp4");
        export_to(path, (Export) { 640, 400, 60, codec, 0.5f }, &j);
        __block int n = 0;
        if (codec == GIF) {
            CGImageSourceRef f = CGImageSourceCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path], NULL);
            n = f ? (int)CGImageSourceGetCount(f) : 0;
            if (f) CFRelease(f);
        } else read_film(path, ^(CVPixelBufferRef b, double t) { n++; });
        check(j.phase == DONE && n == 1, @"a hundredth of a second gives a %s of %d picture", codec == GIF ? "GIF" : "film", n);
    }
    export_to(@"/System/no.mp4", (Export) { 640, 400, 60, HEVC, 0.5f }, &j);
    check(j.phase == FAILED && last_error().length > 0, @"an unwritable folder fails: %@", last_error());
    export_to(in_folder(@"nowhere/no.mp4"), (Export) { 640, 400, 60, HEVC, 0.5f }, &j);
    check(j.phase == FAILED, @"a missing folder fails: %@", last_error());
    // As when the encoder in hardware is away. Speed is nothing that JPEG knows either.
    NSDictionary *speed = @{ (id)kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality: @YES };
    NSMutableDictionary *film = [@{ AVVideoCodecKey: AVVideoCodecTypeJPEG, AVVideoWidthKey: @640, AVVideoHeightKey: @400, AVVideoCompressionPropertiesKey: speed } mutableCopy];
    bool threw = false;
    @try { (void)[AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:film]; } @catch (NSException *x) { threw = true; }
    NSError *error = nil;
    check(threw && picture_input(film, &error) && !error, @"an encoder that cannot hurry is used as it is");
    film[AVVideoCompressionPropertiesKey] = @{ AVVideoProfileLevelKey: @"none" };
    check(!picture_input(film, &error) && error.localizedDescription.length, @"no encoder at all fails: %@", error.localizedDescription);
}

static void strip_and_wave(void) {
    enum { N = 20, W = 128, H = 80 };
    uint8_t *rgba = malloc(W * H * 4);
    int *seen = malloc(N * sizeof *seen);
    __block int count = 0;
    for (int i = 0; i < N; i++) seen[i] = -1;
    double t0 = clock_now();
    lens_strip(N, W, H);
    __block double first = 0;
    // Over when nothing came for a second and a half.
    __block double last = t0;
    spin(20, ^bool {
        int32_t i = lens_strip_take(rgba, W * H * 4);
        if (i < 0) return clock_now() - last > 1.5;
        last = clock_now();
        if (++count == N) first = clock_now() - t0;
        // RGBA, so the red patch has red first. Numbers are 4 pixels a square here.
        int n = 0;
        for (int bit = 0; bit < BITS; bit++) n = n << 1 | (rgba[4 * ((NUMBER_Y + 40) / 20 * W + (NUMBER_X + bit * SIDE + 40) / 20) + 1] > 128);
        seen[i] = n;
        const uint8_t *red = rgba + 4 * (400 / 20 * W + 540 / 20);
        if (!(red[0] > 200 && red[2] < 90)) seen[i] = -2;
        return false;
    });
    int wrong = 0;
    for (int i = 0; i < N; i++) wrong += seen[i] != (int)floor((i + 0.5) * 12 / N * FPS + 1e-3);
    check(wrong == 0, @"%d thumbnails, first full strip after %.0f ms, %d wrong at the end", N, first * 1000, wrong);
    free(rgba);
    free(seen);

    static float wave[2][1200];
    spin(5, ^bool { return lens_wave(0, wave[0], 1200) && lens_wave(1, wave[1], 1200); });
    int bad = 0;
    for (int t = 0; t < 2; t++) for (int i = 0; i < 1200; i++) {
        double into = fmod(i / 100.0 + (t ? 0.5 : 0), 1);
        bool beep = into > 0.005 && into < 0.045 && (!t || i > 40), hush = into > 0.12 && into < 0.93;
        bad += (beep && wave[t][i] < 0.4) || (hush && wave[t][i] > 0.15);
    }
    check(bad == 0, @"the waves are loud on their beeps and quiet between them (%d off)", bad);
}

// Eight times as fast, louder than recorded, and closed or cancelled at bad moments.
static void edges(void) {
    Style s = bare();
    lens_style(&s);
    Cut fast = { 0.5, 10.5, 8 };
    lay(&fast, 1, 60, 1, NULL);
    NSString *path = in_folder(@"fast.mp4");
    Export small = { 1280, 800, 60, HEVC, 0.6f };
    Job j;
    export_to(path, small, &j);
    __block int n = 0, wrong = 0;
    read_film(path, ^(CVPixelBufferRef b, double t) {
        Pixels p = pixels_copy(b);
        wrong += number_in(p) != (int)floor((0.5 + n / 60.0 * 8) * FPS + 1e-3);
        n++;
        free(p.at);
    });
    check(n == 75 && wrong == 0, @"8 times as fast: %d frames, %d wrong", n, wrong);

    Cut some = { 1, 5, 1 };
    lay(&some, 1, 60, 1, NULL);
    export_to(path, small, &j);
    double level[3] = { level_of(path) };
    for (int i = 1; i < 3; i++) {
        lay(&some, 1, 60, 2 * i, NULL);
        export_to(path, small, &j);
        level[i] = level_of(path);
    }
    check(fabs(level[1] / level[0] - 2) < 0.1, @"volume 2 is twice as loud (%.2f, then %.2f)", level[0], level[1]);
    // The beeps are at 0.4, so four times that is past full scale.
    check(level[2] / level[0] < 3.2, @"sound past full scale is bent, not let through (4 times as loud comes out %.1f times)", level[2] / level[0]);

    // An export goes on when its take is closed and another one opened.
    [NSFileManager.defaultManager removeItemAtPath:path error:NULL];
    lay(edited, 3, 60, 1, NULL);
    begin_export(&small, path);
    spin(10, ^bool { Job k; lens_job(&k); return k.progress > 0.1; });
    lens_close();
    open_take();
    lens_style(&s);
    lay(&some, 1, 60, 1, NULL);
    spin(60, ^bool { Job k; lens_job(&k); return k.phase == DONE || k.phase == FAILED; });
    n = 0;
    read_film(path, ^(CVPixelBufferRef b, double t) { n++; });
    check(n == 360, @"closing the take leaves its export whole (%d frames)", n);
    check(wait_ready(), @"and the next take opens meanwhile");

    // The last moment to change one's mind is while the file is being closed.
    [NSFileManager.defaultManager removeItemAtPath:path error:NULL];
    begin_export(&(Export) { 1280, 800, 60, H264, 1 }, path);
    while (lens_job(&j), j.phase == WORKING) usleep(200);
    bool caught = j.phase == FINISHING;
    lens_export_cancel();
    spin(10, ^bool { Job k; lens_job(&k); return k.phase == IDLE || k.phase == DONE; });
    lens_job(&j);
    check(caught && j.phase == IDLE && ![NSFileManager.defaultManager fileExistsAtPath:path], @"cancelled while finishing, no file is left");
}

// Pictures shown just before a key frame are stored after it and lean on the group before.
static void scrubbed(void) {
    Style s = bare();
    lens_style(&s);
    Cut all = { 0, 12, 1 };
    lay(&all, 1, 60, 0, NULL);
    int missing = 0;
    for (int i = 0; i < 16; i++) {
        int at = (i / 2 + 1) * FPS + (i % 2 ? -2 : 1);
        lens_seek((double)at / FPS);
        missing += !spin(1, ^bool {
            uint64_t b = lens_preview(1280, 800);
            if (!b) return false;
            Pixels p = pixels_copy((CVPixelBufferRef)b);
            int n = number_in(p);
            free(p.at);
            return n == at;
        });
    }
    check(missing == 0, @"stepping back and forth over 8 key frames, %d of 16 pictures never come", missing);
}

static void damaged(void) {
    lens_close();
    NSString *before = take_folder;
    take_folder = in_folder(@"damaged");
    [NSFileManager.defaultManager copyItemAtPath:before toPath:take_folder error:NULL];
    // One key frame and one picture half way through a group of 60.
    spoil(in_take(@"screen.mov"), 180, 181, FPS);
    spoil(in_take(@"screen.mov"), 450, 451, FPS);
    open_take();
    check(wait_ready(), @"a film damaged in two places opens");
    Style s = bare();
    lens_style(&s);
    Cut all = { 0, 12, 1 };
    lay(&all, 1, 60, 0, NULL);
    NSString *path = in_folder(@"damaged.mp4");
    Job j;
    export_to(path, (Export) { 1280, 800, 60, HEVC, 0.6f }, &j);
    __block int n = 0, spoiled = 0, stray = 0;
    read_film(path, ^(CVPixelBufferRef b, double t) {
        Pixels p = pixels_copy(b);
        // Up to 3 pictures shown before one are stored after it.
        bool may = (n >= 177 && n < 240) || (n >= 447 && n < 480);
        if (number_in(p) != n++) *(may ? &spoiled : &stray) += 1;
        free(p.at);
    });
    check(j.phase == DONE && n == 720 && spoiled > 0 && stray == 0, @"and exports whole, right again from the next key frame on (%d of %d pictures spoiled, %d elsewhere)", spoiled, n, stray);

    // The last picture before the damage stands in for the damaged ones. What was hidden in it ends with it.
    Cut part = { 2.5, 4, 1 };
    lay(&part, 1, 60, 0, NULL);
    int shown[2];
    for (int hide = 0; hide < 2; hide++) {
        Veil v = { 2, 2.99, (NUMBER_X - 10) / 2560.0f, (NUMBER_Y - 10) / 1600.0f, (SIDE * BITS + 20) / 2560.0f, (SIDE + 20) / 1600.0f, 0 };
        lens_veils(&v, hide);
        export_to(path, (Export) { 1280, 800, 60, HEVC, 0.6f }, &j);
        __block int old = 0;
        read_film(path, ^(CVPixelBufferRef b, double t) {
            Pixels p = pixels_copy(b);
            int number = number_in(p);
            old += t > 0.75 && number > 150 && number < 180;
            free(p.at);
        });
        shown[hide] = old;
    }
    lens_veils(NULL, 0);
    check(shown[0] > 10 && shown[1] == 0, @"a picture that stands in for others brings its own covers (%d frames show it, %d with a cover)", shown[0], shown[1]);
    take_folder = before;
}

// A take the way a real recording leaves it, without camera, sound or cursors.
static void recorded(void) {
    lens_close();
    NSString *before = take_folder;
    take_folder = in_folder(@"recorded");
    [NSFileManager.defaultManager createDirectoryAtPath:take_folder withIntermediateDirectories:YES attributes:nil error:NULL];
    Pixels screen = test_screen();
    as_recorded = true;
    write_film(@"screen.mov", screen, 5 * FPS, FPS, false, 40, ^(Pixels p, int i) { write_number(p, i, NUMBER_X, NUMBER_Y, SIDE); });
    as_recorded = false;
    free(screen.at);
    lens_open(bytes(take_folder), strlen(take_folder.UTF8String), 2, 0, false, false);
    check(wait_ready(), @"a bare take in fragments opens");
    Style s = bare();
    lens_style(&s);
    Cut all = { 0, 5, 1 };
    lay(&all, 1, 60, 1, NULL);
    NSString *path = in_folder(@"recorded.mp4");
    Job j;
    export_to(path, (Export) { 1280, 800, 60, HEVC, 0.8f }, &j);
    __block int n = 0, wrong = 0, worst = 0;
    CGColorSpaceRef p3 = CGColorSpaceCreateWithName(kCGColorSpaceDisplayP3), srgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    read_film(path, ^(CVPixelBufferRef b, double t) {
        Pixels p = pixels_copy(b);
        int want = n;
        while (!kept(want)) want--;
        wrong += number_in(p) != want;
        if (n++ == 100) for (size_t i = 0; i < sizeof patches / sizeof *patches; i++) {
            uint32_t c = patches[i].rgb;
            CGColorRef wide = CGColorCreate(p3, (CGFloat[]) { (c >> 16) / 255.0, (c >> 8 & 255) / 255.0, (c & 255) / 255.0, 1 });
            CGColorRef narrow = CGColorCreateCopyByMatchingToColorSpace(srgb, kCGRenderingIntentRelativeColorimetric, wide, NULL);
            const CGFloat *v = CGColorGetComponents(narrow);
            RGB want_rgb = { lround(fmin(fmax(v[0], 0), 1) * 255), lround(fmin(fmax(v[1], 0), 1) * 255), lround(fmin(fmax(v[2], 0), 1) * 255) };
            worst = MAX(worst, apart(px(p, (patches[i].x + 100) / 2, 200), want_rgb));
            CGColorRelease(wide);
            CGColorRelease(narrow);
        }
        free(p.at);
    });
    CGColorSpaceRelease(p3);
    CGColorSpaceRelease(srgb);
    check(n == 300 && wrong == 0, @"pictures of uneven length: %d frames, %d show the wrong one", n, wrong);
    check(worst <= 3, @"P3 colours arrive as the same colours in sRGB (worst channel off by %d)", worst);
    check([[AVURLAsset assetWithURL:[NSURL fileURLWithPath:path]] tracksWithMediaType:AVMediaTypeAudio].count == 0, @"no sound in, no sound track out");
    static float wave[100];
    check(spin(3, ^bool { return lens_wave(0, wave, 100); }) && wave[50] == 0, @"its wave is flat");
    lens_play(true);
    double t0 = clock_now();
    spin(5, ^bool { Play p; lens_player(&p); return p.at >= 1; });
    check(fabs(clock_now() - t0 - 1) < 0.1, @"it plays without sound at the right pace (1 s in %.2f s)", clock_now() - t0);
    lens_play(false);
    take_folder = before;
}

// A camera that was pulled out after a second.
static void unplugged(void) {
    lens_close();
    NSString *before = take_folder;
    take_folder = in_folder(@"unplugged");
    [NSFileManager.defaultManager createDirectoryAtPath:take_folder withIntermediateDirectories:YES attributes:nil error:NULL];
    Pixels screen = test_screen(), red = pixels_new(CAM_W, CAM_H);
    write_film(@"screen.mov", screen, 4 * FPS, FPS, false, 40, ^(Pixels p, int i) { write_number(p, i, NUMBER_X, NUMBER_Y, SIDE); });
    CGContextRef c = painter(red);
    fill(c, 0xD04040, CGRectMake(0, 0, CAM_W, CAM_H));
    CGContextRelease(c);
    write_film(@"camera.mov", red, CAM_FPS, CAM_FPS, false, 12, ^(Pixels p, int i) {});
    free(screen.at), free(red.at);
    lens_open(bytes(take_folder), strlen(take_folder.UTF8String), 2, 0, false, false);
    check(wait_ready(), @"a take with a short camera film opens");
    Style s = bare();
    s.aspect = 16 / 9.0f;
    lens_style(&s);
    Cut all = { 0, 4, 1 };
    lay(&all, 1, 60, 1, ^(Frame *f, uint32_t i) { f->cam_w = f->cam_h = 1, f->cam_alpha = 1; });
    Pixels during = still(0.5, 1280, 720), after = still(3, 1280, 720);
    RGB there = px(during, 640, 360), gone = px(after, 640, 360);
    check(there.r > 180 && there.g < 100, @"it is seen while it was recorded");
    check(!(gone.r > 180 && gone.g < 100), @"it is gone once it was pulled out, instead of standing still");
    free(during.at), free(after.at);
    take_folder = before;
}

#include "backdrop_test.h"
#include "made_test.h"
#include "crop_test.h"
#include "join_test.h"
#include "adopt_test.h"
#include "song_test.h"
#include "late_test.h"
#include "still_test.h"
#include "click_test.h"
#include "over_test.h"

#include "callout_test.h"
#include "caption_test.h"

typedef struct {
    NSString *name;
    void (*checks[8])(void);
} Group;

static const Group groups[] = {
    { @"look", { colours, geometry, bezel, pointer, bubble, cuts, blur } },
    { @"behind", { scenes, wallpapers } },
    { @"ink", { covers } },
    { @"loupe", { loupe } },
    { @"crop", { cropped, uncropped, straight } },
    { @"text", { texts } },
    { @"caption", { followed, scripts, placed, steady, together } },
    { @"callout", { words_stand, words_set, words_read, callouts_come, arrows_point } },
    { @"play", { preview, playing, winding, strip_and_wave, search_beside } },
    { @"movie", { exports } },
    { @"rest", { gif, trouble } },
    { @"late", { late, other_disk } },
    { @"still", { posters, one_moment } },
    { @"odd", { edges, scrubbed, damaged, recorded, unplugged } },
    { @"voice", { clean_voice } },
    { @"song", { under_a_voice, over_and_over, no_song, clicks_heard } },
    { @"spoken", { spoken_over, words_over, over_killed } },
    { @"unspoken", { over_troubled } },
    { @"person", { cut_out, nobody } },
    { @"face", { faces } },
    { @"tone", { looks } },
    { @"share", { share_sheet } },
    { @"join", { join_alike, join_fitted, join_late, join_more } },
    { @"unjoined", { join_trouble, join_killed } },
};

#include "compose_show.h"

int main(int argc, char **argv) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        folder = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"bloodshot-compose-%d", getpid()]];
        [NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:NULL];
        // For the drawn person, whom only this makes a person, and the microphone that beeps.
        if (argc > 1 && (!strcmp(argv[1], "person") || !strcmp(argv[1], "spoken") || !strcmp(argv[1], "unspoken") || !strcmp(argv[1], "speaking"))) setenv("BLOODSHOT_FAKE", "1", 1);
        if (argc > 1 && !strcmp(argv[1], "play")) setenv("BLOODSHOT_DRIVE", "1", 1);
        lens_boot();
        set_rate = (void *)method_setImplementation(class_getInstanceMethod(AVPlayer.class, @selector(setRate:time:atHostTime:)), (IMP)catch_rate);
        NSString *mode = argc > 1 ? @(argv[1]) : @"", *where = argc > 2 ? @(argv[2]) : folder;
        take_folder = where;
        if ([mode isEqual:@"make"]) write_take(12);
        if ([mode isEqual:@"bench"]) bench(where);
        if ([mode isEqual:@"joining"]) join_until_killed(where);
        if ([mode isEqual:@"adopt"]) adopt_all(where);
        if ([mode isEqual:@"adoption"]) adopt_bench(where);
        if ([mode isEqual:@"speaking"]) speak_until_killed();
        if ([mode isEqual:@"stills"]) stills(where);
        if ([mode isEqual:@"over"]) over(where);
        if ([mode isEqual:@"captions"]) lettered(where);
        if ([mode isEqual:@"cost"]) caption_cost(where);
        for (size_t i = 0; i < sizeof groups / sizeof *groups; i++) {
            if (![mode isEqual:groups[i].name]) continue;
            open_take();
            check(wait_ready(), @"the take opens");
            for (int k = 0; groups[i].checks[k]; k++) groups[i].checks[k]();
            lens_close();
            printf("%s: %s, %d of %d checks passed\n", failures ? "FAIL" : "PASS", argv[1], checks - failures, checks);
        }
        [NSFileManager.defaultManager removeItemAtPath:folder error:NULL];
        [NSFileManager.defaultManager removeItemAtPath:bench_dir().stringByDeletingLastPathComponent error:NULL];
        return failures ? 1 : 0;
    }
}

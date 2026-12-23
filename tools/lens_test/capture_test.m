// Records windows it opens itself, with the fake camera, the fake microphone and a scripted pointer,
// and checks the files by reading them back. Run it with scripts/test_capture.sh.
//
//   capture_test test FOLDER [SMALL_DISK]   all checks
//   capture_test load FOLDER W H SECONDS    what a big recording costs
//   capture_test stage X Y W H SECONDS WORDS   the window that is recorded
#import "movie.h"
#import <QuartzCore/QuartzCore.h>
#import <sys/resource.h>

// The stage: colour patches, the host clock as 24 black and white cells, a square that crosses once
// in two seconds, and text. Points from its top left.

static const int patches[8] = {0xE62440, 0x34C759, 0x0A84FF, 0x808080, 0x101010, 0xF2F2F2, 0xFFCC00, 0x5E5CE6};
enum { PATCH_Y = 20, CELL_X = 10, CELL_W = 12, CELL_Y = 58, CELLS = 24, SQUARE_Y = 91, SQUARE = 30, TEXT_Y = 116, LINE = 18 };

static double cross(double w, double t) { return SQUARE / 2 + (w - SQUARE) * fmod(t, 2) / 2; }

@interface Stage : NSView
@end
@implementation Stage {
    CALayer *cells[CELLS], *square;
}
static NSColor *hex(int c) {
    return [NSColor colorWithSRGBRed:(c >> 16) / 255.0 green:(c >> 8 & 255) / 255.0 blue:(c & 255) / 255.0 alpha:1];
}
- (BOOL)isFlipped { return YES; }
- (CALayer *)box:(CGRect)r colour:(NSColor *)c {
    CALayer *l = CALayer.layer;
    l.frame = r;
    l.backgroundColor = c.CGColor;
    [self.layer addSublayer:l];
    return l;
}
- (void)build {
    double w = self.bounds.size.width;
    self.wantsLayer = YES;
    self.layer.backgroundColor = NSColor.whiteColor.CGColor;
    for (int i = 0; i < 8; i++) [self box:CGRectMake(i * w / 8, 0, w / 8 + 0.5, 2 * PATCH_Y) colour:hex(patches[i])];
    for (int i = 0; i < CELLS; i++) cells[i] = [self box:CGRectMake(CELL_X + i * CELL_W, CELL_Y - 8, CELL_W, 16) colour:NSColor.blackColor];
    square = [self box:CGRectMake(0, SQUARE_Y - SQUARE / 2, SQUARE, SQUARE) colour:NSColor.blackColor];
    static const int inks[3] = {0xC41A16, 0x1C1C1E, 0x0B4F79};
    for (int i = 0; TEXT_Y + (i + 1) * LINE < self.bounds.size.height; i++) {
        CATextLayer *t = CATextLayer.layer;
        t.string = [@"" stringByPaddingToLength:(NSUInteger)(w / 7) withString:@"The quick brown fox jumps over the lazy dog 0123456789. Bloodshot keeps text crisp. " startingAtIndex:0];
        t.font = (__bridge CFTypeRef)[NSFont systemFontOfSize:13];
        t.fontSize = 13;
        t.foregroundColor = hex(inks[i % 3]).CGColor;
        t.contentsScale = 2;
        t.frame = CGRectMake(10, TEXT_Y + i * LINE, w - 20, LINE);
        [self.layer addSublayer:t];
    }
}
- (void)tick:(CADisplayLink *)link {
    double t = link ? link.targetTimestamp : host_now();
    [CATransaction begin];
    CATransaction.disableActions = YES;
    uint32_t ms = (uint32_t)((int64_t)(t * 1000) & ((1 << CELLS) - 1));
    for (int i = 0; i < CELLS; i++) cells[i].backgroundColor = (ms >> i & 1 ? NSColor.whiteColor : NSColor.blackColor).CGColor;
    square.position = CGPointMake(cross(self.bounds.size.width, t), SQUARE_Y);
    [CATransaction commit];
}
@end

// Quiet 1 kHz beeps of 100 ms at each whole second of the host clock.
static void beep(AVAudioEngine *engine) {
    AVAudioFormat *format = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:RATE channels:2];
    AVAudioPlayerNode *node = AVAudioPlayerNode.new;
    [engine attachNode:node];
    [engine connect:node to:engine.mainMixerNode format:format];
    AVAudioPCMBuffer *b = [[AVAudioPCMBuffer alloc] initWithPCMFormat:format frameCapacity:RATE];
    b.frameLength = RATE;
    for (int c = 0; c < 2; c++)
        for (int i = 0; i < RATE; i++) b.floatChannelData[c][i] = i < RATE / 10 ? 0.004 * sin(2 * M_PI * 1000 * i / RATE) : 0;
    [engine startAndReturnError:nil];
    [node scheduleBuffer:b atTime:nil options:AVAudioPlayerNodeBufferLoops completionHandler:nil];
    [node playAtTime:[AVAudioTime timeWithHostTime:[AVAudioTime hostTimeForSeconds:ceil(host_now() + 0.3)]]];
}

static void run_stage(NSArray<NSString *> *a) {
    double x = a[0].doubleValue, y = a[1].doubleValue, w = a[2].doubleValue, h = a[3].doubleValue;
    NSSet *words = [NSSet setWithArray:[a[5] componentsSeparatedByString:@","]];
    NSRect r = NSMakeRect(x, NSScreen.screens[0].frame.size.height - y - h, w, h);
    NSWindow *window = [[NSWindow alloc] initWithContentRect:r styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
    window.title = @"BloodshotStage";
    window.releasedWhenClosed = NO;
    if ([words containsObject:@"top"]) window.level = NSScreenSaverWindowLevel;
    Stage *stage = [[Stage alloc] initWithFrame:NSMakeRect(0, 0, w, h)];
    window.contentView = stage;
    [stage build];
    [stage tick:nil];
    if ([words containsObject:@"back"]) [window orderBack:nil];
    else [window orderFrontRegardless];
    if (![words containsObject:@"still"])
        [[stage displayLinkWithTarget:stage selector:@selector(tick:)] addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    static AVAudioEngine *engine;
    if ([words containsObject:@"beep"]) beep(engine = AVAudioEngine.new);
    if ([words containsObject:@"move"])
        [NSTimer scheduledTimerWithTimeInterval:2 repeats:NO block:^(NSTimer *t) { [window setFrameOrigin:NSMakePoint(r.origin.x + 96, r.origin.y - 64)]; }];
    printf("%ld\n", (long)window.windowNumber);
    fflush(stdout);
    [NSTimer scheduledTimerWithTimeInterval:a[4].doubleValue repeats:NO block:^(NSTimer *t) { exit(0); }];
    [NSApp run];
}

// Reading back

typedef struct { double t, host; float square; } Shot;

@interface Tape : NSObject {
@public
    AVURLAsset *asset;
    AVAssetTrack *video;
    NSArray<AVAssetTrack *> *audio;
    int w, h;
    double seconds;
}
@end
#pragma clang diagnostic ignored "-Wdeprecated-declarations" // reading while blocking is what a test wants
@implementation Tape
- (instancetype)initWith:(NSString *)path {
    self = [super init];
    asset = [AVURLAsset assetWithURL:[NSURL fileURLWithPath:path]];
    video = [asset tracksWithMediaType:AVMediaTypeVideo].firstObject;
    audio = [asset tracksWithMediaType:AVMediaTypeAudio];
    w = video.naturalSize.width, h = video.naturalSize.height;
    seconds = CMTimeGetSeconds(asset.duration);
    return self;
}
- (NSString *)tag:(CFStringRef)key {
    return (__bridge NSString *)CMFormatDescriptionGetExtension((__bridge CMFormatDescriptionRef)video.formatDescriptions.firstObject, key);
}
- (void)pictures:(void (^)(CVPixelBufferRef, double))each {
    AVAssetReader *r = [AVAssetReader assetReaderWithAsset:asset error:nil];
    AVAssetReaderTrackOutput *o = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:video
        outputSettings:@{(id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_420YpCbCr8BiPlanarFullRange)}];
    [r addOutput:o];
    [r startReading];
    for (CMSampleBufferRef b; (b = [o copyNextSampleBuffer]); CFRelease(b)) @autoreleasepool {
        CVPixelBufferRef p = CMSampleBufferGetImageBuffer(b);
        if (!p) continue;
        CVPixelBufferLockBaseAddress(p, kCVPixelBufferLock_ReadOnly);
        each(p, CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(b)));
        CVPixelBufferUnlockBaseAddress(p, kCVPixelBufferLock_ReadOnly);
    }
}
- (NSData *)sound:(int)track {
    AVAssetReader *r = [AVAssetReader assetReaderWithAsset:asset error:nil];
    AVAssetReaderTrackOutput *o = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:audio[track] outputSettings:@{
        AVFormatIDKey: @(kAudioFormatLinearPCM), AVSampleRateKey: @RATE, AVNumberOfChannelsKey: @1, AVLinearPCMBitDepthKey: @32,
        AVLinearPCMIsFloatKey: @YES, AVLinearPCMIsBigEndianKey: @NO, AVLinearPCMIsNonInterleaved: @NO}];
    [r addOutput:o];
    [r startReading];
    NSMutableData *out = NSMutableData.new;
    for (CMSampleBufferRef b; (b = [o copyNextSampleBuffer]); CFRelease(b)) {
        CMBlockBufferRef d = CMSampleBufferGetDataBuffer(b);
        size_t n = CMBlockBufferGetDataLength(d), old = out.length;
        [out increaseLengthBy:n];
        CMBlockBufferCopyDataBytes(d, 0, n, (char *)out.mutableBytes + old);
    }
    return out;
}
@end

static uint8_t luma(CVPixelBufferRef p, double x, double y) {
    return ((uint8_t *)CVPixelBufferGetBaseAddressOfPlane(p, 0))[(size_t)y * CVPixelBufferGetBytesPerRowOfPlane(p, 0) + (size_t)x];
}

// Every picture of a recorded stage: its time in the file, the host time it shows, and where the square is, in points.
static NSData *shots(Tape *tape, CGPoint origin) {
    NSMutableData *out = NSMutableData.new;
    double now = host_now();
    [tape pictures:^(CVPixelBufferRef p, double t) {
        int64_t ms = 0;
        for (int i = 0; i < CELLS; i++)
            ms |= (int64_t)(luma(p, 2 * (CELL_X + (i + 0.5) * CELL_W - origin.x), 2 * (CELL_Y - origin.y)) > 127) << i;
        int64_t top = (int64_t)(now * 1000) >> CELLS;
        if ((top << CELLS | ms) > (int64_t)(now * 1000)) top--;
        double sum = 0, n = 0;
        for (int x = 0; x < tape->w; x++)
            if (luma(p, x, 2 * (SQUARE_Y - origin.y)) < 127) sum += x + 0.5, n++;
        Shot s = {t, ((top << CELLS | ms) + 0.5) / 1000, (float)(sum / n / 2 + origin.x)};
        [out appendBytes:&s length:sizeof s];
    }];
    return out;
}

static NSArray<NSNumber *> *beeps(NSData *sound, float loud) {
    const float *s = sound.bytes;
    NSMutableArray *out = NSMutableArray.new;
    size_t quiet = RATE;
    for (size_t i = 0; i < sound.length / sizeof *s; i++, quiet++)
        if (fabsf(s[i]) > loud) {
            if (quiet > RATE / 4) [out addObject:@((double)i / RATE)];
            quiet = 0;
        }
    return out;
}

// Checking

static int failures;
static void check(bool ok, NSString *what, ...) {
    va_list a;
    va_start(a, what);
    NSString *s = [[NSString alloc] initWithFormat:what arguments:a];
    va_end(a);
    printf("  %s  %s\n", ok ? "ok  " : "FAIL", s.UTF8String);
    fflush(stdout);
    failures += !ok;
}

static void spin(double seconds) {
    double end = host_now() + seconds;
    while (host_now() < end) @autoreleasepool {
        NSEvent *e = [NSApp nextEventMatchingMask:NSEventMaskAny untilDate:[NSDate dateWithTimeIntervalSinceNow:0.004] inMode:NSDefaultRunLoopMode dequeue:YES];
        if (e) [NSApp sendEvent:e];
    }
}

static Rec rec(void) {
    Rec r;
    lens_rec(&r);
    return r;
}

// Waits until the recording is in one of the phases, given as bits. False after `limit` seconds.
static bool reach(uint32_t phases, double limit) {
    for (double end = host_now() + limit; host_now() < end; spin(0.004))
        if (phases >> rec().phase & 1) return true;
    return false;
}

static NSString *trouble(void) {
    uint8_t s[512];
    return text(s, lens_error(s, sizeof s));
}

static NSString *root;
static NSString *folder(NSString *name) {
    NSString *dir = [root stringByAppendingPathComponent:name];
    [NSFileManager.defaultManager removeItemAtPath:dir error:nil];
    [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return dir;
}
static NSArray *listing(NSString *dir) {
    return [[NSFileManager.defaultManager contentsOfDirectoryAtPath:dir error:nil] sortedArrayUsingSelector:@selector(compare:)];
}

// Another copy of this program. Its first line of output is the answer.
static NSTask *launch(NSArray *args, uint64_t *answer) {
    NSTask *t = NSTask.new;
    t.executableURL = NSBundle.mainBundle.executableURL;
    t.arguments = args;
    NSPipe *out = NSPipe.new;
    t.standardOutput = out;
    [t launchAndReturnError:nil];
    NSData *line = out.fileHandleForReading.availableData;
    *answer = text(line.bytes, line.length).longLongValue;
    return t;
}
static NSTask *stage(double x, double y, double w, double h, double seconds, NSString *words, uint64_t *id) {
    // The lock screen would lie over it, and an area would record that.
    if ([CFBridgingRelease(CGSessionCopyCurrentDictionary())[@"CGSSessionScreenIsLocked"] boolValue]) {
        printf("FAIL: the screen is locked, so nothing more can be recorded. Unlock it and run this again.\n");
        exit(1);
    }
    NSTask *t = launch(@[@"stage", @(x).stringValue, @(y).stringValue, @(w).stringValue, @(h).stringValue, @(seconds).stringValue, words], id);
    spin(0.3); // it is on screen now
    return t;
}

static void start(Capture c, NSString *dir) {
    c.mic = mic_state() != CLOSED;
    lens_rec_start(&c, (Bytes)dir.UTF8String, strlen(dir.UTF8String));
}
static void open_fakes(void) {
    lens_cam_open((Bytes)"fake:camera", 11);
    lens_mic_open((Bytes)"fake:mic", 8);
}
static void close_fakes(void) {
    lens_cam_close();
    lens_mic_close();
}

// The recording most of the checks look at: a window with everything on, paused once.
// Stages whose pictures are counted lie on top: macOS draws a covered window as rarely as 12 times a second.
enum { X = 60, Y = 330, W = 480, H = 320 };

static void test_everything(void) {
    printf("a window with sound, camera, pointer and a pause\n");
    uint64_t id;
    NSTask *s = stage(X, Y, W, H, 14, @"top,beep", &id);
    open_fakes();
    spin(1);
    NSString *dir = folder(@"all");
    start((Capture){.id = id, .kind = WINDOW, .fps = 60, .system = 1}, dir);
    check(reach(1 << ROLLING, 5), @"it rolls");
    spin(2.6);
    lens_rec_pause(true);
    double paused = host_now();
    check(rec().phase == PAUSED, @"it pauses at once");
    spin(1.3);
    double still = rec().elapsed;
    lens_rec_pause(false);
    paused = host_now() - paused;
    spin(3);
    // Reading in small steps has to give the same as reading at the end.
    Event some[7];
    NSMutableData *steps = NSMutableData.new;
    for (size_t n; (n = lens_rec_events(steps.length / sizeof *some, some, 7));) [steps appendBytes:some length:n * sizeof *some];
    lens_rec_stop();
    double asked = host_now();
    check(rec().phase == FINISHING, @"it stops at once");
    check(reach(1 << DONE, 5), @"the files are closed %.0f ms after the stop", (host_now() - asked) * 1000);
    Rec r = rec();
    close_fakes();
    [s terminate];

    check(fabs(r.elapsed - still - 3) < 0.05 && fabs(still - 2.6) < 0.05, @"the clock stands during the pause (%.3f, then %.3f)", still, r.elapsed);
    check(r.w == 2 * W && r.h == 2 * H && r.scale == 2 && r.dropped == 0 && r.system && r.mic, @"%ux%u at %gx, %u dropped", r.w, r.h, r.scale, r.dropped);
    NSArray *files = listing(dir);
    check([files isEqual:(@[@"camera.mov", @"cursor-0.png", @"cursors.txt", @"events.part", @"screen.mov"])], @"files: %@", [files componentsJoinedByString:@" "]);

    Tape *tape = [[Tape alloc] initWith:[dir stringByAppendingPathComponent:@"screen.mov"]];
    FourCharCode codec = CMFormatDescriptionGetMediaSubType((__bridge CMFormatDescriptionRef)tape->video.formatDescriptions[0]);
    check(tape->w == 2 * W && tape->h == 2 * H && codec == 'hvc1', @"screen.mov is %dx%d hvc1", tape->w, tape->h);
    check([[tape tag:kCMFormatDescriptionExtension_ColorPrimaries] isEqual:@"ITU_R_709_2"] && [[tape tag:kCMFormatDescriptionExtension_TransferFunction] isEqual:@"IEC_sRGB"]
          && [[tape tag:kCMFormatDescriptionExtension_YCbCrMatrix] isEqual:@"ITU_R_709_2"] && [tape tag:kCMFormatDescriptionExtension_FullRangeVideo].boolValue,
          @"tagged %@ %@ %@ full range", [tape tag:kCMFormatDescriptionExtension_ColorPrimaries], [tape tag:kCMFormatDescriptionExtension_TransferFunction], [tape tag:kCMFormatDescriptionExtension_YCbCrMatrix]);
    double video = CMTimeGetSeconds(tape->video.timeRange.duration);
    check(fabs(tape->seconds - r.elapsed) < 0.05 && fabs(video - r.elapsed) < 0.05, @"duration %.3f, picture %.3f, expected %.3f", tape->seconds, video, r.elapsed);
    check(tape->audio.count == 2, @"%lu sound tracks", tape->audio.count);

    // The picture against its own clock
    NSData *data = shots(tape, CGPointZero);
    const Shot *shot = data.bytes;
    size_t n = data.length / sizeof *shot;
    double gap = 0, off = 0, before = 0, after = 0, late = 0, astray = 0;
    size_t cut = 0;
    while (cut < n && shot[cut].t < still - 0.001) cut++; // the first picture after the pause
    // That one and the last are the resting screen, held, so they show an older time.
    for (size_t i = 0; i < cut; i++) before += (shot[i].host - shot[i].t) / cut;
    for (size_t i = cut + 1; i + 1 < n; i++) after += (shot[i].host - shot[i].t) / (n - cut - 2);
    for (size_t i = 0; i < n; i++) {
        if (i) gap = MAX(gap, shot[i].t - shot[i - 1].t);
        if (i != cut && i + 1 < n) late = MAX(late, fabs(shot[i].host - shot[i].t - (i < cut ? before : after)));
        if (shot[i].square > 0) astray = MAX(astray, fabs(shot[i].square - cross(W, shot[i].host)));
    }
    off = after - before - paused;
    // This display moves on in steps finer than a frame, so one picture that is missing leaves 33 to 42 ms, two leave 50.
    check(n > 0.97 * 60 * r.elapsed && n < 1.03 * 60 * r.elapsed && gap < 0.046, @"%zu pictures for %.2f s, longest step %.1f ms", n, r.elapsed, gap * 1000);
    check(late < 0.02, @"each picture is at most %.1f ms from the time it shows", late * 1000);
    check(astray < 1, @"the square is at most %.2f points from where that time puts it", astray);
    check(fabs(off) < 0.012, @"the pause took %.3f s out, %.1f ms from exact", after - before, off * 1000);

    __block double worst = 0;
    [tape pictures:^(CVPixelBufferRef p, double t) {
        for (int i = 0; i < 8; i++) {
            double red = patches[i] >> 16, green = patches[i] >> 8 & 255, blue = patches[i] & 255, y = 0.2126 * red + 0.7152 * green + 0.0722 * blue;
            size_t x = (size_t)((i + 0.5) * tape->w / 8) & ~1ul, row = 2 * PATCH_Y;
            const uint8_t *c = (uint8_t *)CVPixelBufferGetBaseAddressOfPlane(p, 1) + row / 2 * CVPixelBufferGetBytesPerRowOfPlane(p, 1) + x;
            worst = MAX(worst, MAX(fabs(luma(p, x, row) - y), MAX(fabs(c[0] - 128 - (blue - y) / 1.8556), fabs(c[1] - 128 - (red - y) / 1.5748))));
        }
    }];
    check(worst <= 2, @"eight colours are at most %.1f of 255 levels off in any picture", worst);

    // Sound against the picture
    for (int track = 0; track < (int)tape->audio.count; track++) {
        NSArray<NSNumber *> *on = beeps([tape sound:track], track ? 0.1 : 0.0015);
        double far = 0;
        int heard = 0;
        for (NSNumber *b in on) {
            double t = b.doubleValue, host = t + (t < still ? before : after);
            if (t < 0.05 || fabs(t - still) < 0.15) continue; // a beep that was on already
            far = MAX(far, fabs(host - round(host)));
            heard++;
        }
        // The system labels its own sound up to 36 ms after the moment the app asked for.
        check(heard >= 4 && far < (track ? 0.02 : 0.05), @"%s: %d beeps, at most %.1f ms from the whole second in the picture", track ? "mic" : "system", heard, far * 1000);
        double length = CMTimeGetSeconds(tape->audio[track].timeRange.duration);
        check(fabs(length - r.elapsed) < 0.05, @"%s: %.3f s long", track ? "mic" : "system", length);
    }

    // Camera against the picture
    Tape *face = [[Tape alloc] initWith:[dir stringByAppendingPathComponent:@"camera.mov"]];
    check(face->w == 1920 && face->h == 1080 && r.cam_w == 1920 && r.cam_h == 1080, @"camera.mov is %dx%d", face->w, face->h);
    check(fabs(face->seconds + r.cam_start - r.elapsed) < 0.1 && r.cam_start >= 0 && r.cam_start < 0.05, @"camera: %.3f s long, starts at %.4f", face->seconds, r.cam_start);
    __block double apart = 0, lastFace = -1, faceGap = 0;
    [face pictures:^(CVPixelBufferRef p, double c) {
        double t = c + r.cam_start, host = t + (t < still ? before : after);
        if (lastFace >= 0) faceGap = MAX(faceGap, c - lastFace);
        lastFace = c;
        // The clock behind the person counts thirtieths of a host second in 16 bits, the first light worth the most.
        int count = 0;
        for (int i = 0; i < 16; i++) count = count * 2 + (luma(p, 276 + i % 4 * 36, 580 + i / 4 * 36) > 128);
        apart = MAX(apart, fabs(remainder(count / 30.0 - host, 65536 / 30.0)));
    }];
    check(apart < 0.02 && faceGap < 0.07, @"camera: at most %.1f ms from the picture's clock, longest step %.0f ms", apart * 1000, faceGap * 1000);

    // Events against the script
    size_t count = 0;
    Event all[4096];
    count = lens_rec_events(0, all, 4096);
    check(count && all[0].t == 0 && all[0].kind == MOVE, @"%zu events, the first at 0", count);
    check(memcmp(steps.bytes, all, steps.length) == 0 && steps.length / sizeof *all > count / 2, @"reading along gave the same events");
    bool sorted = true;
    double path = 0;
    int downs = 0, ups = 0, keys = 0, scrolls = 0;
    double press[2] = {0};
    for (size_t i = 0; i < count; i++) {
        Event e = all[i];
        if (i && e.t < all[i - 1].t) sorted = false;
        if (e.kind == DOWN && downs < 2) press[downs] = e.t;
        downs += e.kind == DOWN, ups += e.kind == UP, keys += e.kind == KEY, scrolls += e.kind == SCROLL;
        double wall = e.t < still + 0.0001 ? e.t : e.t + paused; // seconds from the first picture, as in the script
        if (fabs(e.t - still) < 0.01 || e.t == 0) continue;
        double k = MAX(0, MIN(1, (wall - 0.5) / 1.5)), k2 = MAX(0, MIN(1, (wall - 4.5) / 1));
        double x = 0.25 + 0.5 * k - 0.25 * k2, y = 0.25 + 0.25 * k;
        path = MAX(path, MAX(fabs(e.x - x), fabs(e.y - y)));
    }
    check(sorted, @"they are in order of time");
    check(path < 0.004, @"at most %.4f of the picture from the script's path", path);
    check(downs == 2 && ups == 2 && keys == 1 && scrolls == 1, @"%d down, %d up, %d key, %d scroll; the click during the pause is gone", downs, ups, keys, scrolls);
    check(fabs(press[0] - 2.2) < 0.001 && fabs(press[1] + paused - 5.8) < 0.001, @"presses at %.4f and %.4f", press[0], press[1]);

    NSString *list = [NSString stringWithContentsOfFile:[dir stringByAppendingPathComponent:@"cursors.txt"] encoding:NSUTF8StringEncoding error:nil];
    NSImageRep *arrow = [NSBitmapImageRep imageRepWithContentsOfFile:[dir stringByAppendingPathComponent:@"cursor-0.png"]];
    int cn; double hx, hy, cw, ch;
    check(sscanf(list.UTF8String, "%d %lf %lf %lf %lf", &cn, &hx, &hy, &cw, &ch) == 5 && arrow.pixelsWide >= 4 * cw, @"pointer picture %ldx%ld for %gx%g points, tip at %g %g", arrow.pixelsWide, arrow.pixelsHigh, cw, ch, hx, hy);
}

// `x y` are 0..1 in the stage of `test_everything`. Written before `lens_boot` reads it.
static void write_script(NSString *path) {
    struct { double t, x, y; const char *what; } rows[] = {
        {0, 0.25, 0.25, "move"}, {0.5, 0.25, 0.25, "move"}, {2, 0.75, 0.5, "move"}, {2.2, 0.75, 0.5, "down"}, {2.3, 0.75, 0.5, "up"},
        {3.2, 0.75, 0.5, "down"}, {3.3, 0.75, 0.5, "up"}, // paused
        {4.2, 0.75, 0.5, "key"}, {4.3, 0.75, 0.5, "scroll"}, {4.5, 0.75, 0.5, "move"}, {5.5, 0.5, 0.5, "move"}, {5.8, 0.5, 0.5, "down"}, {5.9, 0.5, 0.5, "up"}};
    NSMutableString *s = NSMutableString.new;
    for (size_t i = 0; i < sizeof rows / sizeof *rows; i++) [s appendFormat:@"%g %g %g %s\n", rows[i].t, X + W * rows[i].x, Y + H * rows[i].y, rows[i].what];
    [s writeToFile:path atomically:NO encoding:NSUTF8StringEncoding error:nil];
}

static void test_move(void) {
    printf("a window that moves\n");
    uint64_t id;
    NSTask *s = stage(X, Y, W, H, 8, @"top,move", &id);
    start((Capture){.id = id, .kind = WINDOW, .fps = 60}, folder(@"move"));
    reach(1 << ROLLING, 5);
    spin(3);
    lens_rec_stop();
    check(reach(1 << DONE, 5), @"done");
    [s terminate];
    Event all[4096];
    size_t n = lens_rec_events(0, all, 4096);
    double jump = 0, y = 0;
    for (size_t i = 1; i < n; i++)
        if (fabs(all[i].x - all[i - 1].x) > 0.1) jump = all[i].x - all[i - 1].x, y = all[i].y - all[i - 1].y;
    check(fabs(jump + 96.0 / W) < 0.01 && fabs(y + 64.0 / H) < 0.01, @"the pointer moved by %.3f %.3f in the picture when the window went the other way", jump, y);
    Tape *tape = [[Tape alloc] initWith:[root stringByAppendingPathComponent:@"move/screen.mov"]];
    NSData *data = shots(tape, CGPointZero);
    const Shot *shot = data.bytes;
    double astray = 0;
    for (size_t i = 0; i < data.length / sizeof *shot; i++) astray = MAX(astray, fabs(shot[i].square - cross(W, shot[i].host)));
    check(astray < 1, @"the picture stayed on the window (%.2f points)", astray);
}

static void test_area(void) {
    printf("an area of the display, covered by the stage\n");
    uint64_t id;
    NSTask *s = stage(X, Y, W, H, 8, @"top", &id);
    start((Capture){.id = CGMainDisplayID(), .kind = AREA, .fps = 60, .x = X + 4, .y = Y + 40, .w = 401, .h = 200}, folder(@"area"));
    reach(1 << ROLLING, 5);
    spin(0.5);
    // As the recorder's own controls would, a green window opens on top of the area.
    NSWindow *own = [[NSWindow alloc] initWithContentRect:NSMakeRect(X + 100, NSScreen.screens[0].frame.size.height - Y - 200, 100, 60)
                                                styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
    own.releasedWhenClosed = NO;
    own.backgroundColor = hex(0x00FF00);
    own.level = NSScreenSaverWindowLevel + 1;
    [own orderFrontRegardless];
    spin(1);
    lens_rec_stop();
    check(reach(1 << DONE, 5), @"done %@", trouble());
    [own close];
    [s terminate];
    Rec r = rec();
    Tape *tape = [[Tape alloc] initWith:[root stringByAppendingPathComponent:@"area/screen.mov"]];
    check(tape->w == 802 && tape->h == 400 && r.w == 802 && r.h == 400, @"401x200 points are %dx%d pixels", tape->w, tape->h);
    NSData *data = shots(tape, CGPointMake(4, 40));
    const Shot *shot = data.bytes;
    size_t n = data.length / sizeof *shot;
    double late = 0, astray = 0;
    for (size_t i = 1; i + 1 < n; i++) {
        late = MAX(late, fabs(shot[i].host - shot[i].t - (shot[1].host - shot[1].t)));
        double want = cross(W, shot[i].host);
        if (want > 25 && want < 385) astray = MAX(astray, fabs(shot[i].square - want));
    }
    __block int least = 255;
    [tape pictures:^(CVPixelBufferRef p, double t) {
        const uint8_t *c = (uint8_t *)CVPixelBufferGetBaseAddressOfPlane(p, 1) + 130 * CVPixelBufferGetBytesPerRowOfPlane(p, 1);
        least = MIN(least, c[2 * 146 + 1]); // Cr in the middle of the green window
    }];
    check(least > 80, @"our own window on top of it is left out (Cr %d, green has 12)", least);
    check(n > 60 * r.elapsed * 0.95 && late < 0.02 && astray < 1, @"%zu pictures of the right place, within %.1f ms and %.2f points", n, late * 1000, astray);
    Event all[512];
    size_t count = lens_rec_events(0, all, 512);
    check(count && fabs(all[0].x - (0.25 * W - 4) / 401) < 0.001 && fabs(all[0].y - (0.25 * H - 40) / 200) < 0.001, @"the pointer is at %.3f %.3f of the area", all[0].x, all[0].y);
}

static void test_still(void) {
    printf("a window where nothing happens\n");
    uint64_t id;
    NSTask *s = stage(X, Y, W, H, 9, @"still", &id);
    start((Capture){.id = id, .kind = WINDOW, .fps = 60}, folder(@"still"));
    check(reach(1 << ROLLING, 5), @"it rolls");
    spin(3.2);
    lens_rec_stop();
    reach(1 << DONE, 5);
    [s terminate];
    Rec r = rec();
    Tape *tape = [[Tape alloc] initWith:[root stringByAppendingPathComponent:@"still/screen.mov"]];
    double video = CMTimeGetSeconds(tape->video.timeRange.duration);
    __block int n = 0;
    [tape pictures:^(CVPixelBufferRef p, double t) { n++; }];
    check(fabs(video - r.elapsed) < 0.02 && fabs(video - 3.2) < 0.05 && n < 30, @"%d pictures hold for %.3f s of %.3f", n, video, r.elapsed);
}

static void test_cancel(void) {
    printf("cancel\n");
    uint64_t id;
    NSTask *s = stage(X, Y, W, H, 8, @"", &id);
    open_fakes();
    spin(0.5);
    NSString *dir = folder(@"cancel");
    [@"mine" writeToFile:[dir stringByAppendingPathComponent:@"keep.txt"] atomically:NO encoding:NSUTF8StringEncoding error:nil];
    start((Capture){.id = id, .kind = WINDOW, .fps = 60, .system = 1}, dir);
    reach(1 << ROLLING, 5);
    spin(1.2);
    unsigned long during = listing(dir).count;
    lens_rec_cancel();
    check(reach(1 << IDLE, 5) && during > 2 && [listing(dir) isEqual:@[@"keep.txt"]], @"%lu files while rolling, then only what was there: %@", during, [listing(dir) componentsJoinedByString:@" "]);
    start((Capture){.id = id, .kind = WINDOW, .fps = 60}, dir);
    lens_rec_cancel();
    check(reach(1 << IDLE, 5) && [listing(dir) isEqual:@[@"keep.txt"]], @"the same before the first picture");
    start((Capture){.id = id, .kind = WINDOW, .fps = 60}, dir);
    lens_rec_stop();
    check(reach(1 << FAILED, 5) && [listing(dir) isEqual:@[@"keep.txt"]] && trouble().length, @"a stop before the first picture fails: %@", trouble());
    close_fakes();
    [s terminate];
}

static void test_ends(void) {
    printf("recordings that end by themselves\n");
    start((Capture){.id = 0x7ffffff0, .kind = WINDOW, .fps = 60}, folder(@"none"));
    check(reach(1 << FAILED, 3) && trouble().length && !listing([root stringByAppendingPathComponent:@"none"]).count, @"no such window: %@", trouble());
    uint64_t id;
    NSTask *s = stage(X, Y, W, H, 8, @"", &id);
    NSString *dir = folder(@"closed");
    start((Capture){.id = id, .kind = WINDOW, .fps = 60}, dir);
    reach(1 << ROLLING, 5);
    spin(1.5);
    [s terminate];
    check(reach(1 << DONE, 3) && trouble().length, @"window closed: %@", trouble());
    Tape *tape = [[Tape alloc] initWith:[dir stringByAppendingPathComponent:@"screen.mov"]];
    check(fabs(tape->seconds - rec().elapsed) < 0.05 && tape->seconds > 1.4 && tape->seconds < 2, @"with %.2f s kept", tape->seconds);
}

// Runs before this process records anything. The system tells recorders apart by their bundle, and to it
// all command line tools are one, so the second one to connect ends what the first is doing.
static void test_killed(void) {
    printf("killed while recording\n");
    uint64_t rolling;
    NSTask *victim = launch(@[@"victim", folder(@"killed")], &rolling);
    spin(4);
    kill(victim.processIdentifier, SIGKILL);
    spin(0.5);
    Tape *tape = [[Tape alloc] initWith:[root stringByAppendingPathComponent:@"killed/screen.mov"]];
    __block int n = 0;
    [tape pictures:^(CVPixelBufferRef p, double t) { n++; }];
    check(tape->seconds > 1.5 && n > 90, @"killed while rolling: %.2f s and %d pictures still play", tape->seconds, n);
}

static NSString *disk; // a small one
static void test_full_disk(void) {
    if (!disk) return;
    printf("a disk that fills up\n");
    uint64_t id;
    NSTask *s = stage(X, Y, W, H, 15, @"", &id);
    NSString *dir = [disk stringByAppendingPathComponent:@"take"];
    long long room = [[NSFileManager.defaultManager attributesOfFileSystemForPath:disk error:nil][NSFileSystemFreeSize] longLongValue];
    [[NSMutableData dataWithLength:room - 800000] writeToFile:[disk stringByAppendingPathComponent:@"filler"] atomically:NO];
    [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    start((Capture){.id = id, .kind = WINDOW, .fps = 60}, dir);
    check(reach(1 << DONE | 1 << FAILED, 12) && rec().phase == DONE, @"it ends as phase %u: %@", rec().phase, trouble());
    [s terminate];
    Tape *tape = [[Tape alloc] initWith:[dir stringByAppendingPathComponent:@"screen.mov"]];
    __block int n = 0;
    [tape pictures:^(CVPixelBufferRef p, double t) { n++; }];
    check(tape->seconds > 1 && fabs(tape->seconds - rec().elapsed) < 0.05 && n > 50, @"with %.2f s and %d pictures that play", tape->seconds, n);
}

static void pixel(CVPixelBufferRef p, int x, int y, uint8_t out[4]) {
    memcpy(out, (uint8_t *)CVPixelBufferGetBaseAddress(p) + y * CVPixelBufferGetBytesPerRow(p) + x * 4, 4);
}

static CVPixelBufferRef bubble(Bubble b) {
    for (double end = host_now() + 3; host_now() < end; spin(0.004)) {
        CVPixelBufferRef p = (CVPixelBufferRef)(uintptr_t)lens_cam_frame(&b);
        if (p && CVPixelBufferGetWidth(p) == b.w && CVPixelBufferGetHeight(p) == b.h) return p;
    }
    return NULL;
}

static void test_bubble(void) {
    printf("the live camera and microphone\n");
    double before = host_now();
    open_fakes();
    check(host_now() - before < 0.02, @"opening them takes %.1f ms of the main thread", (host_now() - before) * 1000);
    Bubble b = {.w = 300, .h = 300, .radius = 150, .crop = 1};
    CVPixelBufferRef p = bubble(b);
    check(p && CVPixelBufferGetIOSurface(p) && CVPixelBufferGetPixelFormatType(p) == kCVPixelFormatType_32BGRA, @"a picture %.0f ms after opening", (host_now() - before) * 1000);
    if (!p) return;
    CVPixelBufferLockBaseAddress(p, 1);
    uint8_t c[4], m[4];
    double area = 0;
    bool premultiplied = true;
    for (int y = 0; y < 300; y++) for (int x = 0; x < 300; x++) {
        pixel(p, x, y, c);
        area += c[3] / 255.0;
        premultiplied &= c[0] <= c[3] + 1 && c[1] <= c[3] + 1 && c[2] <= c[3] + 1;
    }
    pixel(p, 0, 0, c), pixel(p, 150, 150, m);
    check(c[3] == 0 && m[3] == 255 && premultiplied && fabs(area - M_PI * 150 * 150) < 40, @"a circle of %.0f pixels, %.0f expected", area, M_PI * 150 * 150);
    CVPixelBufferUnlockBaseAddress(p, 1);

    // The same corner radius as a continuous curve: same diagonal, more taken off beside it.
    double sides[2];
    for (int k = 0; k < 2; k++) {
        p = bubble((Bubble){.w = 400 + k, .h = 240, .radius = 60, .squircle = k, .crop = 1});
        CVPixelBufferLockBaseAddress(p, 1);
        sides[k] = 0;
        for (int y = 0; y < 120; y++) for (int x = 0; x < 120; x++) pixel(p, x, y, c), sides[k] += 1 - c[3] / 255.0;
        CVPixelBufferUnlockBaseAddress(p, 1);
    }
    check(fabs(sides[0] - (1 - M_PI / 4) * 3600) < 10 && sides[1] > sides[0] && sides[1] < sides[0] * 1.35, @"a corner takes off %.0f pixels, a continuous one %.0f", sides[0], sides[1]);

    // Which part of the camera is seen: a row above the person's head, with a print on the left and the sky on the right.
    b = (Bubble){.w = 640, .h = 360, .crop = 1};
    uint8_t plain[4], flipped[4];
    CVPixelBufferRetain(p = bubble(b));
    b.mirror = 1;
    CVPixelBufferRef q = bubble(b);
    for (int i = 0; i < 3 && q; i++) q = bubble(b); // surely drawn mirrored
    int agree = 0, moved = 0;
    CVPixelBufferLockBaseAddress(p, 1), CVPixelBufferLockBaseAddress(q, 1);
    for (int x = 20; x < 620; x += 10) {
        pixel(p, x, 60, plain), pixel(q, 639 - x, 60, flipped);
        agree += abs(plain[0] - flipped[0]) + abs(plain[1] - flipped[1]) + abs(plain[2] - flipped[2]) < 12;
        pixel(q, x, 60, flipped);
        moved += abs(plain[0] - flipped[0]) + abs(plain[1] - flipped[1]) + abs(plain[2] - flipped[2]) > 60;
    }
    CVPixelBufferUnlockBaseAddress(p, 1), CVPixelBufferUnlockBaseAddress(q, 1);
    CVPixelBufferRelease(p);
    check(agree > 57 && moved > 25, @"mirrored: %d of 60 columns match from the other side, %d would not from this one", agree, moved);

    // From the lamp's foot to the glass of the window are 682 of the camera's 1920 pixels.
    b = (Bubble){.w = 640, .h = 360, .crop = 2};
    for (int i = 0; i < 4 && q; i++) q = bubble(b);
    CVPixelBufferLockBaseAddress(q, 1);
    int lamp = 0, glass = 640;
    do pixel(q, lamp++, 206, c); while (c[2] > 140 && lamp < 640);
    do pixel(q, --glass, 206, c); while (MIN(c[0], MIN(c[1], c[2])) < 235 && glass > 0);
    CVPixelBufferUnlockBaseAddress(q, 1);
    check(abs(glass - lamp - 454) <= 2, @"crop 2 shows them %d pixels apart, 454 expected", glass - lamp);

    float low = 1, high = 0;
    for (double end = host_now() + 1.6; host_now() < end; spin(0.004)) low = MIN(low, lens_mic_level()), high = MAX(high, lens_mic_level());
    check(low < 0.02 && high > 0.7 && high <= 1, @"the meter goes from %.2f to %.2f", low, high);
    close_fakes();
    check(lens_cam_frame(&b) == 0 && lens_mic_level() == 0, @"nothing after closing");
}

// Waits until both devices say so. False after `limit` seconds.
static bool become(uint32_t cam, uint32_t mic, double limit) {
    for (double end = host_now() + limit; host_now() < end; spin(0.004))
        if (lens_state(CAMERA) == cam && lens_state(MIC) == mic) return true;
    return false;
}
static bool listed(void) {
    Device d[32];
    return lens_devices(CAMERA, d, 32) && !strcmp((char *)d[0].id, "fake:camera") && lens_devices(MIC, d, 32) && !strcmp((char *)d[0].id, "fake:mic");
}

static void test_states(void) {
    printf("devices that fail\n");
    check(become(CLOSED, CLOSED, 0.1), @"closed at first");
    open_fakes();
    check(become(LIVE, LIVE, 2), @"then live");
    close_fakes();
    set_fakes(@"fail");
    open_fakes();
    check(become(DEAD, DEAD, 1), @"dead when they cannot be opened");
    set_fakes(@"1");
    open_fakes();
    check(become(LIVE, LIVE, 2), @"live when they are opened once more");
    close_fakes();
    set_fakes(@"mute");
    open_fakes();
    check(become(LIVE, MUTE, 4), @"a microphone without a sound is mute");
    close_fakes();
    set_fakes(@"unplug=1-4.5");
    lens_scan();
    open_fakes();
    spin(0.8);
    check(become(LIVE, LIVE, 0.1) && listed(), @"live and listed");
    spin(0.6);
    check(!listed(), @"gone from the lists when they are unplugged");
    check(become(DEAD, DEAD, 3), @"and dead");
    check(become(LIVE, LIVE, 3), @"live when they are back");
    spin(0.3);
    check(listed(), @"and listed");
    close_fakes();
    set_fakes(@"1");
}

static void test_lists(void) {
    printf("targets and devices\n");
    uint64_t id, gen = lens_scan_gen();
    NSTask *s = stage(X, Y, W, H, 6, @"", &id);
    NSWindow *own = [[NSWindow alloc] initWithContentRect:NSMakeRect(X, 200, 200, 100) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
    own.releasedWhenClosed = NO;
    [own orderFrontRegardless];
    lens_scan();
    for (double end = host_now() + 5; lens_scan_gen() == gen && host_now() < end;) spin(0.004);
    Target t[256];
    size_t n = lens_targets(t, 256);
    check(n && t[0].kind == DISPLAY && t[0].id == CGMainDisplayID() && t[0].scale == 2 && t[0].w == CGDisplayBounds(CGMainDisplayID()).size.width && t[0].name[0], @"%zu targets, the main display first: %gx%g", n, t[0].w, t[0].h);
    int found = -1, mine = 0;
    for (size_t i = 0; i < n; i++) {
        if (t[i].kind == WINDOW && t[i].id == id) found = (int)i;
        mine += t[i].kind == WINDOW && t[i].id == (uint64_t)own.windowNumber;
    }
    check(found > 0 && t[found].x == X && t[found].y == Y && t[found].w == W && t[found].h == H && !strcmp((char *)t[found].name, "BloodshotStage") && t[found].display == t[0].id, @"the stage is target %d, \"%s\" of %s", found, found > 0 ? (char *)t[found].name : "", found > 0 ? (char *)t[found].app : "");
    check(!mine, @"our own window is not listed");
    [own close];
    [s terminate];
    Device d[32];
    size_t cams = lens_devices(CAMERA, d, 32);
    check(cams && !strcmp((char *)d[0].id, "fake:camera"), @"%zu cameras, the fake one first", cams);
    size_t mics = lens_devices(MIC, d, 32);
    check(mics && !strcmp((char *)d[0].id, "fake:mic"), @"%zu microphones, the fake one first", mics);
    check(lens_allowed(SCREEN) == GRANTED && lens_allowed(CAMERA) == GRANTED, @"allowed");
}

static void test_pointer(void) {
    printf("pointer pictures\n");
    NSString *dir = folder(@"pointer");
    dispatch_queue_t q = dispatch_queue_create("test", NULL);
    Pointer *p = [[Pointer alloc] initWithFolder:[NSURL fileURLWithPath:dir] queue:q poke:^(Poke k) {}];
    NSCursor *arrow = NSCursor.arrowCursor, *copy = [[NSCursor alloc] initWithImage:[arrow.image copy] hotSpot:arrow.hotSpot];
    uint32_t a = [p shapeOf:arrow], b = [p shapeOf:NSCursor.IBeamCursor], c = [p shapeOf:arrow], d = [p shapeOf:copy], e = [p shapeOf:NSCursor.pointingHandCursor];
    check(a == 0 && b == 1 && c == 0 && d == 0 && e == 2, @"arrow %u, beam %u, arrow again %u, a copy of it %u, hand %u", a, b, c, d, e);
    __block bool done = false;
    [p stop:^{ done = true; }];
    for (double end = host_now() + 3; !done && host_now() < end;) spin(0.01);
    check([listing(dir) isEqual:(@[@"cursor-0.png", @"cursor-1.png", @"cursor-2.png", @"cursors.txt"])], @"saved once each");
}

static uint32_t kept(unsigned short code, NSEventModifierFlags held, NSString *typed) {
    return kept_of_key([NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:held timestamp:0 windowNumber:0 context:nil
                                      characters:typed charactersIgnoringModifiers:typed isARepeat:NO keyCode:code]);
}

// Records the movie `test_capture.sh` made, so this one works on a locked screen.
static void test_keys(void) {
    printf("keys and marks\n");
    const NSEventModifierFlags cmd = NSEventModifierFlagCommand, shift = NSEventModifierFlagShift, opt = NSEventModifierFlagOption, ctrl = NSEventModifierFlagControl, caps = NSEventModifierFlagCapsLock;
    // Every key there is, but for the ten with a name.
    int told = 0;
    for (unsigned short code = 0; code < 128; code++) {
        if ([@[@36, @76, @53, @48, @51, @49, @123, @124, @125, @126] containsObject:@(code)]) continue;
        NSEventModifierFlags writing[] = {0, shift, opt, shift | opt, caps, caps | shift};
        for (int i = 0; i < 6; i++) told += kept(code, writing[i], @"s") != 0;
    }
    check(told == 0, @"nothing is kept of a key that can write (%d of 708 were)", told);
    check(kept(40, cmd, @"k") == ('K' | 1 << 24) && kept(40, cmd | shift, @"K") == ('K' | 3 << 24) && kept(40, ctrl | opt, @"\v") == ('K' | 12 << 24), @"a shortcut keeps its letter and what was held");
    check(kept(36, 0, @"\r") == u'⏎' && kept(53, 0, @"\e") == u'⎋' && kept(49, cmd, @" ") == (u'␣' | 1 << 24) && kept(124, opt, @"") == (u'→' | 4 << 24), @"keys without a letter keep their sign");
    check(kept(96, cmd, @"\uF708") == 0, @"a function key has none");

    NSString *before = pointer_script, *file = [root stringByAppendingPathComponent:@"keys.script"];
    [@"0 100 100 move\n0.4 100 100 key\n0.5 100 100 key ⇧⌘P\n0.6 200 100 key ⏎\n0.7 200 100 mark\n3 200 100 move\n" writeToFile:file atomically:NO encoding:NSUTF8StringEncoding error:nil];
    pointer_script = file, screen_movie = @"build/clock.mov";
    lens_rec_mark();
    start((Capture){.id = CGMainDisplayID(), .kind = DISPLAY, .fps = 60}, folder(@"keys"));
    check(reach(1 << ROLLING, 5), @"rolling");
    spin(1);
    double at = rec().elapsed;
    lens_rec_mark();
    spin(0.2);
    lens_rec_pause(true);
    spin(0.1);
    lens_rec_mark();
    spin(0.1);
    lens_rec_pause(false);
    spin(0.3);
    lens_rec_stop();
    reach(1 << DONE, 5);
    lens_rec_mark();
    spin(0.1);
    pointer_script = before, screen_movie = nil;
    Event all[4096];
    size_t n = lens_rec_events(0, all, 4096);
    NSMutableString *said = NSMutableString.new;
    double mark = 0;
    for (size_t i = 0; i < n; i++) {
        if (all[i].kind == KEY) [said appendFormat:@"%x ", all[i].arg];
        if (all[i].kind == MARK) [said appendString:@"mark "], mark = all[i].t;
    }
    check([said isEqual:@"0 3000050 23ce mark mark "], @"the take has these: %@", said);
    check(fabs(mark - at) < 0.05, @"a mark made now is in the take now (%.3f, %.3f)", mark, at);
}

static void test_locked(void) {
    printf("a Mac that is locked\n");
    screen_movie = @"build/clock.mov";
    start((Capture){.id = CGMainDisplayID(), .kind = DISPLAY, .fps = 60}, folder(@"locked"));
    check(reach(1 << ROLLING, 5), @"rolling");
    spin(0.5);
    [NSNotificationCenter.defaultCenter postNotificationName:@"com.apple.screenIsLocked" object:nil];
    double at = rec().elapsed;
    spin(0.5);
    check(rec().phase == PAUSED && rec().elapsed == at, @"it is paused, so the lock screen is not recorded");
    lens_rec_pause(false);
    spin(0.5);
    lens_rec_stop();
    check(reach(1 << DONE, 5) && fabs(rec().elapsed - 1) < 0.1, @"it goes on when asked, and ends whole (%.2f s)", rec().elapsed);
    start((Capture){.id = CGMainDisplayID(), .kind = DISPLAY, .fps = 60}, folder(@"locked2"));
    [NSNotificationCenter.defaultCenter postNotificationName:@"com.apple.screenIsLocked" object:nil];
    check(reach(1 << PAUSED, 5), @"locked before the first picture, it starts paused");
    spin(0.5);
    check(rec().elapsed < 0.05, @"and takes nothing");
    lens_rec_pause(false);
    spin(0.6);
    lens_rec_stop();
    check(reach(1 << DONE, 5) && fabs(rec().elapsed - 0.6) < 0.1, @"until it is asked to go on (%.2f s)", rec().elapsed);
    screen_movie = nil;
}

// The strip of 20 squares that `tools/stage` draws into a phone, highest bit first, as seconds. Negative
// when it is not there. `wide` looks for the picture of the turned phone in the middle of the upright one.
static double strip(CVPixelBufferRef p, bool wide) {
    double k = wide ? 1206.0 / 2622 : 1, x = wide ? 277 : 41, y = wide ? 374 : 754, down = wide ? (2622 - 1206 * k) / 2 : 0;
    int ms = 0;
    for (int i = 0; i < 20; i++) {
        int v = luma(p, (x + (i + 0.5) * 16) * 3 * k, down + y * 3 * k);
        if (v > 40 && v < 215) return -1;
        ms = ms << 1 | (v > 127);
    }
    return ms / 1000.0;
}
static bool phone_listed(void) {
    Target t[256];
    for (size_t i = lens_targets(t, 256); i--;) if (t[i].kind == PHONE) return !strcmp((char *)t[i].name, "Test iPhone") && t[i].id;
    return false;
}
static uint64_t scan(void) {
    uint64_t gen = lens_scan_gen();
    lens_scan();
    for (double end = host_now() + 5; lens_scan_gen() == gen && host_now() < end;) spin(0.004);
    Target t[256];
    for (size_t i = lens_targets(t, 256); i--;) if (t[i].kind == PHONE) return t[i].id;
    return 0;
}

static void test_phone(void) {
    printf("a phone on the cable\n");
    check(!scan(), @"nothing is listed without one");
    phone_movie = @"build/phone";
    uint64_t id = scan();
    check(phone_listed(), @"it is listed by its name");

    // Turned from 2 to 4, paused in between, marked once
    set_fakes(@"turn=2.5-4.5");
    double set = host_now();
    open_fakes();
    NSString *dir = folder(@"phone");
    start((Capture){.id = id, .kind = PHONE, .fps = 60, .system = 1}, dir);
    check(reach(1 << ROLLING, 5), @"it rolls %.2f s after it was asked to", host_now() - set);
    double base = host_now() - rec().elapsed;
    while (host_now() < set + 1.2) spin(0.01);
    lens_rec_mark();
    double marked = rec().elapsed;
    lens_rec_pause(true);
    double held = rec().elapsed, paused = host_now();
    spin(0.7);
    lens_rec_pause(false);
    paused = host_now() - paused;
    while (host_now() < set + 6) spin(0.01);
    lens_rec_stop();
    check(reach(1 << DONE, 5), @"done %@", trouble());
    close_fakes();
    Rec r = rec();
    NSArray *files = listing(dir);
    check([files isEqual:(@[@"camera.mov", @"events.part", @"screen.mov"])], @"files: %@", [files componentsJoinedByString:@" "]);
    Tape *tape = [[Tape alloc] initWith:[dir stringByAppendingPathComponent:@"screen.mov"]];
    check(tape->w == 1206 && tape->h == 2622 && r.w == 1206 && r.h == 2622 && r.scale == 3, @"%dx%d at %gx", tape->w, tape->h, r.scale);
    Event e[8];
    size_t n = lens_rec_events(0, e, 8);
    check(n == 1 && e[0].kind == MARK && e[0].x == 0.5 && e[0].y == 0.5 && fabs(e[0].t - marked) < 0.05, @"the only event is the mark, in the middle");

    // Each picture against the clock in it. The clock starts again whenever the phone is turned.
    const double *turns = (double[]){set + 2.5 - base - paused, set + 4.5 - base - paused};
    double *off = (double[]){NAN, NAN, NAN};
    __block double far = 0, last = -1, gap = 0, dirt = 0, soft = 0;
    __block int shown = 0, lost = 0;
    [tape pictures:^(CVPixelBufferRef p, double t) {
        if (last >= 0) gap = MAX(gap, t - last);
        last = t, shown++;
        int part = t < turns[0] ? 0 : t < turns[1] ? 1 : 2;
        double clock = strip(p, part == 1), host = t < held ? t : t + paused;
        // The two pictures around a turn or the pause may be either.
        bool edge = fabs(t - turns[0]) < 0.12 || fabs(t - turns[1]) < 0.12 || fabs(t - held) < 0.05 || t > r.elapsed - 0.05;
        if (edge) return;
        if (clock < 0) { lost++; return; }
        if (isnan(off[part])) off[part] = host - clock;
        far = MAX(far, fabs(host - clock - off[part]));
        if (part != 1) return;
        for (int y = 20; y < 1000; y += 49) dirt = MAX(dirt, MAX(luma(p, 603, y), luma(p, 603, 2621 - y)));
        int grey = 0; // where the last black square ends on the light ground
        for (int x = 0; x < 40; x++) {
            int v = luma(p, (277 + 320) * 3 * 1206 / 2622 - 20 + x, 1033.6 + 374 * 3 * 1206 / 2622);
            grey += v > 40 && v < 215;
        }
        soft = MAX(soft, grey);
    }];
    // How many are dropped depends on who else uses the encoder, and this runs beside others.
    check(lost == 0 && shown > 100 && far < 0.02 && gap < 0.4, @"%d pictures, %u dropped, each at most %.1f ms from the clock in it, longest step %.0f ms", shown, r.dropped, far * 1000, gap * 1000);
    check(dirt < 3 && soft <= 2, @"turned, it lies in the middle on black (%.0f) with sharp edges (%.0f pixels)", dirt, soft);
    double begins = off[1];
    check(fabs(begins + base - set - 2.5) < 0.12, @"it turns %.0f ms after the phone was turned", (begins + base - set - 2.5) * 1000);

    check(tape->audio.count == 2 && fabs(tape->seconds - r.elapsed) < 0.05, @"%lu sound tracks, %.3f s of %.3f", tape->audio.count, tape->seconds, r.elapsed);
    for (int track = 0; track < 2; track++) {
        double wrong = 0;
        int heard = 0;
        for (NSNumber *b in beeps([tape sound:track], 0.1)) {
            double t = b.doubleValue, host = base + t + (t < held ? 0 : paused);
            if (t < 0.05 || fabs(t - held) < 0.15) continue;
            wrong = MAX(wrong, fabs(host - round(host))), heard++;
        }
        check(heard >= 3 && wrong < 0.02, @"%s: %d beeps, at most %.1f ms from the whole second", track ? "mic" : "phone", heard, wrong * 1000);
    }

    set_fakes(@"pull=1.5-3");
    start((Capture){.id = id, .kind = PHONE, .fps = 60, .system = 1}, dir = folder(@"pulled"));
    check(reach(1 << DONE, 4) && trouble().length, @"pulled: %@", trouble());
    tape = [[Tape alloc] initWith:[dir stringByAppendingPathComponent:@"screen.mov"]];
    check(fabs(tape->seconds - rec().elapsed) < 0.05 && tape->seconds > 1.2 && tape->seconds < 1.6, @"with %.2f s kept", tape->seconds);
    spin(0.3);
    check(!phone_listed(), @"it is gone from the list");
    spin(1.2);
    check(phone_listed(), @"and there again once it is attached");

    set_fakes(@"mum=0-0.5 dark=0.5-1.5");
    start((Capture){.id = id, .kind = PHONE, .fps = 60}, dir = folder(@"asleep"));
    spin(1.5);
    check(rec().phase == STARTING, @"a phone that gives nothing, or black, is waited for");
    check(reach(1 << ROLLING, 1), @"until it wakes up");
    spin(0.5);
    lens_rec_stop();
    reach(1 << DONE, 5);
    __block double first = -2;
    [[[Tape alloc] initWith:[dir stringByAppendingPathComponent:@"screen.mov"]] pictures:^(CVPixelBufferRef p, double t) { if (first == -2) first = strip(p, false); }];
    check(first >= 0, @"and the recording begins with its screen");
    set_fakes(@"mum=0-9");
    start((Capture){.id = id, .kind = PHONE, .fps = 60}, dir = folder(@"never"));
    spin(0.3);
    lens_rec_cancel();
    check(reach(1 << IDLE, 2) && !listing(dir).count, @"cancelled while waiting, nothing is left");
    set_fakes(@"1");
    phone_movie = nil;
}

static void test_tray(void) {
    printf("menu bar item\n");
    lens_tray(0, 0);
    spin(0.2);
    NSButton *button = nil;
    for (NSWindow *w in NSApp.windows)
        for (NSMutableArray<NSView *> *all = [NSMutableArray arrayWithObject:w.contentView]; all.count; [all removeObjectAtIndex:0]) {
            if ([all[0] isKindOfClass:NSButton.class] && [w.className containsString:@"StatusBar"]) button = (NSButton *)all[0];
            [all addObjectsFromArray:all[0].subviews];
        }
    check(button.image.template && button.image.size.height == 18, @"a template icon of 18 points");
    [button performClick:nil];
    check(lens_tray_took() == 1 && lens_tray_took() == 0, @"a click is answered once");
    lens_tray(1, 83);
    check([button.title isEqual:@"1:23"] && !button.image.template, @"recording shows %@", button.title);
    lens_tray(0, 0);
    check(!button.title.length && button.image.template, @"and goes away again");
}

// A minute of sound from a device 0.03 percent fast, relabelled by 16 ms at 10 s, silent from 30.2 to 30.6.
static void test_sound(void) {
    printf("sound that is out of step\n");
    NSString *dir = folder(@"sound");
    Sound *sound = [[Sound alloc] initWithChannels:1];
    Movie *m = [[Movie alloc] initWithFile:[NSURL fileURLWithPath:[dir stringByAppendingPathComponent:@"a.mov"]] width:640 height:480 fps:60 screen:true sound:@[sound]];
    CVPixelBufferRef p;
    CVPixelBufferCreate(NULL, 640, 480, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, (__bridge CFDictionaryRef)@{(id)kCVPixelBufferIOSurfacePropertiesKey: @{}}, &p);
    [m put:p at:0];
    enum { N = 512 };
    double step = N / (RATE * 1.0003);
    for (double t = 0; t < 60; t += step) {
        double shift = t < 10 ? 0 : 0.016;
        float s[N];
        for (int i = 0; i < N; i++) {
            double at = t + shift + step * i / N, beep = at - floor(at);
            s[i] = beep < 0.1 ? 0.5 * sin(2 * M_PI * 440 * beep) : 0;
        }
        if (t < 30.2 || t > 30.6) [sound put:(const float *[]){s} count:N at:t + shift];
        if (t > m.last + 0.5) [m put:p at:t], usleep(5000); // or the encoder refuses what comes a hundred times too fast
    }
    __block bool done = false;
    [m finishAt:60 then:^{ done = true; }];
    for (double end = host_now() + 5; !done && host_now() < end;) spin(0.01);
    Tape *tape = [[Tape alloc] initWith:m.file.path];
    NSArray<NSNumber *> *on = beeps([tape sound:0], 0.1);
    double settled = 0, eased = 0;
    for (NSNumber *b in on) {
        double t = b.doubleValue, off = fabs(t - round(t));
        *(t > 9.5 && t < 14.5 ? &eased : &settled) = MAX(t > 9.5 && t < 14.5 ? eased : settled, off);
    }
    check(on.count == 60 && settled < 0.003 && eased < 0.02, @"%lu beeps in a minute, at most %.1f ms off, %.1f while easing over", on.count, settled * 1000, eased * 1000);
    check(fabs(CMTimeGetSeconds(tape->audio[0].timeRange.duration) - 60) < 0.01, @"%.3f s long", CMTimeGetSeconds(tape->audio[0].timeRange.duration));
}

// Four seconds with a beep in each, while the disk takes nothing.
static void test_busy(void) {
    printf("sound while the disk is busy\n");
    NSString *dir = folder(@"busy");
    Sound *sounds[] = { [[Sound alloc] initWithChannels:1], [[Sound alloc] initWithChannels:1] };
    Movie *m = [[Movie alloc] initWithFile:[NSURL fileURLWithPath:[dir stringByAppendingPathComponent:@"a.mov"]] width:640 height:480 fps:60 screen:true sound:@[sounds[0], sounds[1]]];
    CVPixelBufferRef p;
    CVPixelBufferCreate(NULL, 640, 480, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, (__bridge CFDictionaryRef)@{(id)kCVPixelBufferIOSurfacePropertiesKey: @{}}, &p);
    set_fakes(@"1 busy=0-99");
    enum { N = RATE / 10 };
    for (int k = 0; k < 40; k++) {
        float s[N];
        for (int i = 0; i < N; i++) s[i] = k % 10 ? 0 : 0.5 * sin(2 * M_PI * 440 * i / RATE);
        for (int i = 0; i < 2; i++) [sounds[i] put:(const float *[]){s} count:N at:k / 10.0];
        [m put:p at:k / 10.0];
    }
    check(sounds[0].taken == 0 && fabs(sounds[0].waits - 4) < 0.001, @"%.1f s wait", sounds[0].waits);
    set_fakes(@"1");
    __block bool done = false;
    [m finishAt:4 then:^{ done = true; }];
    for (double end = host_now() + 5; !done && host_now() < end;) spin(0.01);
    Tape *tape = [[Tape alloc] initWith:m.file.path];
    for (int i = 0; i < 2; i++) {
        NSArray<NSNumber *> *on = beeps([tape sound:i], 0.1);
        double off = 0;
        for (NSUInteger k = 0; k < on.count; k++) off = MAX(off, fabs(on[k].doubleValue - k));
        check(on.count == 4 && off < 0.003, @"track %d has %lu beeps, at most %.1f ms off", i, on.count, off * 1000);
    }
    CVPixelBufferRelease(p);
}

// What a big recording costs. Nothing here passes or fails. The stage hangs over the right edge of the
// display with 60 points showing.
static void load(double w, double h, double seconds) {
    uint64_t id;
    NSTask *s = stage(NSScreen.screens[0].frame.size.width - 60, 0, w, h, seconds + 6, @"top", &id);
    open_fakes();
    spin(1);
    NSString *dir = folder(@"load");
    start((Capture){.id = id, .kind = WINDOW, .fps = 60}, dir);
    reach(1 << ROLLING, 5);
    spin(0.5);
    struct rusage a, b;
    getrusage(RUSAGE_SELF, &a);
    double t = host_now();
    while (host_now() - t < seconds) usleep(20000), CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0, true);
    getrusage(RUSAGE_SELF, &b);
    t = host_now() - t;
    double user = (b.ru_utime.tv_sec - a.ru_utime.tv_sec) + (b.ru_utime.tv_usec - a.ru_utime.tv_usec) / 1e6;
    double sys = (b.ru_stime.tv_sec - a.ru_stime.tv_sec) + (b.ru_stime.tv_usec - a.ru_stime.tv_usec) / 1e6;
    lens_rec_stop();
    reach(1 << DONE, 5);
    [s terminate];
    Rec r = rec();
    Tape *tape = [[Tape alloc] initWith:[dir stringByAppendingPathComponent:@"screen.mov"]];
    __block int n = 0;
    __block double last = -1;
    static int steps[6];
    [tape pictures:^(CVPixelBufferRef p, double at) {
        if (last >= 0) steps[MIN(5, (int)lround((at - last) * 120))]++;
        last = at, n++;
    }];
    double size = [[NSFileManager.defaultManager attributesOfItemAtPath:[dir stringByAppendingPathComponent:@"screen.mov"] error:nil] fileSize];
    printf("%ux%u for %.1f s: %.1f%% of a core (user %.1f, system %.1f), %d pictures = %.1f a second, %u dropped, %.1f Mbit/s\n", r.w, r.h, r.elapsed,
           (user + sys) / t * 100, user / t * 100, sys / t * 100, n, n / r.elapsed, r.dropped, size * 8 / 1e6 / r.elapsed);
    printf("steps between pictures in 1/120 s: 1:%d 2:%d 3:%d 4:%d more:%d\n", steps[1], steps[2], steps[3], steps[4], steps[5]);
}

// An alert in the process that also asks whether an app may go on seeing the screen. That question comes about once a
// month, so this one stands in for it.
static CFUserNotificationRef ask_something(void) {
    SInt32 error = 0;
    NSDictionary *words = @{ (id)kCFUserNotificationAlertHeaderKey : @"A test of Bloodshot", (id)kCFUserNotificationAlertMessageKey : @"This goes away by itself." };
    return CFUserNotificationCreate(NULL, 8, kCFUserNotificationPlainAlertLevel | kCFUserNotificationNoDefaultButtonFlag, &error, (__bridge CFDictionaryRef)words);
}
static void take_back(CFUserNotificationRef alert) {
    CFUserNotificationCancel(alert);
    CFRelease(alert);
}
// Seconds until the host answers something else than `now`, or `limit`.
static double while_it_says(uint32_t now, double limit) {
    double t0 = host_now();
    while (lens_knocked() == now && host_now() - t0 < limit) spin(0.01);
    return host_now() - t0;
}

static void test_question(void) {
    enum { CLEAR, UNSURE, ASKING };
    printf("a question of macOS\n");
    check(lens_knocked() == CLEAR, @"nothing is asked before a recording");
    lens_knock();
    uint32_t first = lens_knocked();
    double quiet = while_it_says(UNSURE, 5);
    check(first == UNSURE && lens_knocked() == CLEAR && quiet < 2.1, @"without a question it is through after %.2f s, before the countdown is", quiet);

    lens_knock();
    CFUserNotificationRef alert = ask_something();
    double seen = while_it_says(UNSURE, 5);
    check(lens_knocked() == ASKING, @"a question is noticed after %.2f s", seen);
    spin(1);
    check(lens_knocked() == ASKING, @"and stands there until it is answered");
    lens_knock();
    check(lens_knocked() == ASKING, @"also for a countdown that begins meanwhile");
    take_back(alert);
    double gone = while_it_says(ASKING, 3);
    check(lens_knocked() == CLEAR, @"its answer is noticed after %.2f s", gone);

    alert = ask_something();
    spin(1);
    lens_knock();
    double held = while_it_says(UNSURE, 5);
    check(lens_knocked() == CLEAR && held < 2.1, @"one that stood there before, of whomever, holds up nothing");
    take_back(alert);
    spin(0.5);
}

int main(int argc, char **argv) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        NSApp.activationPolicy = NSApplicationActivationPolicyAccessory;
        NSMutableArray<NSString *> *args = [NSProcessInfo.processInfo.arguments mutableCopy];
        NSString *mode = args[1];
        [args removeObjectsInRange:NSMakeRange(0, 2)];
        if ([mode isEqual:@"stage"]) return run_stage(args), 0;
        root = args[0];
        [NSFileManager.defaultManager createDirectoryAtPath:root withIntermediateDirectories:YES attributes:nil error:nil];
        NSString *script = [root stringByAppendingPathComponent:@"pointer.script"];
        write_script(script);
        setenv("BLOODSHOT_FAKE", "1", 1);
        setenv("BLOODSHOT_POINTER", script.UTF8String, 1);
        if ([mode isEqual:@"load"] && args.count > 4) unsetenv("BLOODSHOT_POINTER"); // the real one, to see what it costs
        [NSApp finishLaunching];
        lens_boot();
        if ([mode isEqual:@"load"]) return load(args[1].doubleValue, args[2].doubleValue, args[3].doubleValue), 0;
        if ([mode isEqual:@"victim"]) {
            root = root.stringByDeletingLastPathComponent;
            uint64_t id;
            stage(X, Y, W, H, 6, @"top", &id);
            open_fakes();
            start((Capture){.id = id, .kind = WINDOW, .fps = 60, .system = 1}, args[0]);
            printf("rolling\n");
            fflush(stdout);
            spin(8); // until it is killed
            return 0;
        }
        if (args.count > 1) disk = args[1];
        static const struct { const char *name; void (*run)(void); } tests[] = {
            {"killed", test_killed}, {"everything", test_everything}, {"move", test_move}, {"area", test_area}, {"still", test_still},
            {"cancel", test_cancel}, {"ends", test_ends}, {"disk", test_full_disk}, {"pointer", test_pointer}, {"keys", test_keys}, {"locked", test_locked}, {"phone", test_phone}, {"tray", test_tray},
            {"lists", test_lists}, {"states", test_states}, {"bubble", test_bubble}, {"sound", test_sound}, {"busy", test_busy}, {"question", test_question}};
        const char *only = getenv("ONLY");
        for (size_t i = 0; i < sizeof tests / sizeof *tests; i++)
            if (!only || strstr(only, tests[i].name)) tests[i].run();
        printf(failures ? "FAIL: %d checks\n" : "PASS\n", failures);
        return failures ? 1 : 0;
    }
}

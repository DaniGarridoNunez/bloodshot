// The parts of compose_test.m for two recordings that become one. Every picture says in squares which one it is.

enum { JOIN_W = 1280, JOIN_H = 800, JOIN_X = 100, JOIN_Y = 200, JOIN_SIDE = 40, JOIN_CAM = 30 };
typedef struct { double t; int number; } Seen;

// How a recording to be joined is made.
typedef struct {
    NSString *name;
    double seconds, cam_start; // No camera when that is negative.
    int w, h, fps;
    int first;                 // The number of its first picture. That of the camera is 1000 later.
    bool sound;
} Half;

// Sound without a rhythm, so that it fits in one place only. It begins and ends in a pure tone, which hides no click.
static float *noise(double seconds, long seed) {
    size_t n = (size_t)(seconds * 48000) + 48000, end = (size_t)(seconds * 48000);
    float *v = malloc(n * sizeof *v), low = 0;
    srand48(seed);
    for (size_t i = 0; i < n; i++) {
        low += 0.3 * (drand48() - 0.5 - low);
        v[i] = (i > 9600 && i + 9600 < end ? 0.8 * low : 0) + 0.4 * cos(2 * M_PI * 300 * i / 48000);
    }
    return v;
}

static NSString *make_half(Half h) {
    NSString *before = take_folder, *with = [in_folder(h.name) stringByAppendingPathExtension:@"bloodshot"];
    [NSFileManager.defaultManager createDirectoryAtPath:with withIntermediateDirectories:YES attributes:nil error:NULL];
    take_folder = with;
    float *own = noise(h.seconds, h.first);
    spoken = own;
    Pixels base = pixels_new(h.w, h.h);
    CGContextRef c = painter(base);
    fill(c, h.first ? 0x3060E0 : 0x20A060, CGRectMake(0, 0, h.w, h.h));
    CGContextRelease(c);
    write_film(@"screen.mov", base, (int)(h.seconds * h.fps), h.fps, h.sound, 8, ^(Pixels p, int i) { write_number(p, h.first + i, JOIN_X, JOIN_Y, JOIN_SIDE); });
    if (h.cam_start >= 0) {
        Pixels cam = pixels_new(640, 480);
        c = painter(cam);
        fill(c, h.first ? 0xD04040 : 0xF0C030, CGRectMake(0, 0, 640, 480));
        CGContextRelease(c);
        write_film(@"camera.mov", cam, (int)((h.seconds - h.cam_start) * JOIN_CAM), JOIN_CAM, false, 4, ^(Pixels p, int i) { write_number(p, h.first + 1000 + i, JOIN_X, JOIN_Y, 20); });
        free(cam.at);
    }
    free(base.at), free(own);
    spoken = NULL;
    write_cursors();
    take_folder = before;
    return with;
}

// The pictures of a film and when they are shown. The squares begin at `x`, `y` and are `side` wide.
static NSData *seen_in(NSString *path, double x, double y, double side) {
    NSMutableData *all = [NSMutableData data];
    read_film(path, ^(CVPixelBufferRef b, double t) {
        Pixels p = pixels_copy(b);
        Seen s = { t, 0 };
        for (int bit = 0; bit < BITS; bit++) s.number = s.number << 1 | (px(p, x + (bit + 0.5) * side, y + side / 2).g > 128);
        [all appendBytes:&s length:sizeof s];
        free(p.at);
    });
    return all;
}

// The compressed bytes of every picture, to see that they were not encoded again.
static NSData *stored(NSString *path) {
    NSURL *film = [NSURL fileURLWithPath:path];
    AVSampleCursor *c = [[[AVURLAsset assetWithURL:film] tracksWithMediaType:AVMediaTypeVideo][0] makeSampleCursorAtFirstSampleInDecodeOrder];
    NSData *file = [NSData dataWithContentsOfURL:film];
    NSMutableData *all = [NSMutableData data];
    do {
        AVSampleCursorStorageRange r = c.currentSampleStorageRange;
        [all appendBytes:(const uint8_t *)file.bytes + r.offset length:r.length];
    } while ([c stepInDecodeOrderByCount:1] == 1);
    return all;
}

// Track `n` of the sound, one channel at 48 kHz from second 0.
static NSData *track_of(NSString *path, NSUInteger n) {
    AVURLAsset *asset = [AVURLAsset assetWithURL:[NSURL fileURLWithPath:path]];
    NSArray *tracks = [asset tracksWithMediaType:AVMediaTypeAudio];
    if (n >= tracks.count) return nil;
    AVAssetReader *r = [AVAssetReader assetReaderWithAsset:asset error:NULL];
    AVAssetReaderTrackOutput *o = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:tracks[n] outputSettings:@{ AVFormatIDKey: @(kAudioFormatLinearPCM), AVSampleRateKey: @48000, AVNumberOfChannelsKey: @1, AVLinearPCMBitDepthKey: @32, AVLinearPCMIsFloatKey: @YES, AVLinearPCMIsBigEndianKey: @NO, AVLinearPCMIsNonInterleaved: @NO }];
    [r addOutput:o];
    [r startReading];
    NSMutableData *all = [NSMutableData data];
    CMSampleBufferRef s;
    while ((s = [o copyNextSampleBuffer])) {
        size_t at = (size_t)llround(CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(s)) * 48000) * 4, size = CMSampleBufferGetTotalSampleSize(s);
        if (all.length < at + size) all.length = at + size;
        CMBlockBufferCopyDataBytes(CMSampleBufferGetDataBuffer(s), 0, size, (uint8_t *)all.mutableBytes + at);
        CFRelease(s);
    }
    return all;
}

// How many milliseconds later than in `was` the sound in `is` comes, both from their second `a` and `b` on.
static double lag_of(NSData *was, double a, NSData *is, double b, double seconds) {
    const float *v = (const float *)was.bytes + (size_t)llround(a * 48000), *w = (const float *)is.bytes + (size_t)llround(b * 48000);
    int best = 0;
    double top = -1;
    for (int lag = -480; lag <= 480; lag++) {
        double sum = 0;
        for (size_t i = 480; i < seconds * 48000 - 480; i++) sum += v[i] * w[i + lag];
        if (sum > top) top = sum, best = lag;
    }
    return best / 48.0;
}

static const double SEAM = 1.25; // As `reel.SEAM`.

static Join join_of(Half a, Half b) {
    Join j = { .end = a.seconds, .at = a.seconds + SEAM, .to = a.seconds + SEAM + b.seconds, .cam_b = fmax(b.cam_start, 0), .cursors = 1, .system_a = a.sound, .mic_a = a.sound, .system_b = b.sound, .mic_b = b.sound, .filmed_a = a.cam_start >= 0, .filmed_b = b.cam_start >= 0 };
    j.cam = a.cam_start >= 0 ? a.cam_start : j.at + j.cam_b;
    return j;
}

static NSString *joined_dir(void) {
    uint8_t path[1024];
    return [[NSString alloc] initWithBytes:path length:lens_join_dir(path, sizeof path) encoding:NSUTF8StringEncoding];
}

static Job join_wait(void) {
    __block Job j;
    spin(120, ^bool { lens_joined(&j); return j.phase != WORKING; });
    return j;
}

static NSString *join_two(Half a, Half b, NSString *first, NSString *second) {
    Join where = join_of(a, b);
    lens_join(&where, bytes(first), strlen(first.UTF8String), bytes(second), strlen(second.UTF8String));
    Job j = join_wait();
    if (j.phase != DONE) printf("      %s\n", last_error().UTF8String);
    return joined_dir();
}

static NSString *file_in(NSString *dir, NSString *name) { return [dir stringByAppendingPathComponent:name]; }

// Whether the pictures `is` are those of `a` and then those of `b`, `shift` seconds later. `off` is the worst time.
static bool follow_on(NSData *is, NSData *a, NSData *b, double shift, double from, double *off) {
    size_t n = is.length / sizeof(Seen), na = a.length / sizeof(Seen), nb = b.length / sizeof(Seen);
    const Seen *s = is.bytes, *p = a.bytes, *q = b.bytes;
    *off = 0;
    if (n != na + nb) return false;
    for (size_t i = 0; i < n; i++) {
        Seen want = i < na ? p[i] : (Seen) { q[i - na].t + shift, q[i - na].number };
        // The first of the second is there from its very beginning.
        if (i == na) want.t = fmax(from, 0);
        if (s[i].number != want.number) return false;
        *off = fmax(*off, fabs(s[i].t - want.t));
    }
    return true;
}

// Two that were made alike, and everything that has to be where it was.
static void join_alike(void) {
    lens_close();
    Half a = { @"alike a", 4, 0.2, JOIN_W, JOIN_H, 30, 0, true }, b = { @"alike b", 3, 0.3, JOIN_W, JOIN_H, 60, 500, true };
    NSString *first = make_half(a), *second = make_half(b);
    [@"own" writeToFile:file_in(first, @"song.m4a") atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    // What agents did to the first alone, how it looked in the Finder and what still waits for its edit stay with it.
    for (NSString *name in @[ @"faces.bin", @"agent.json", @"waiting-5.json", @"QuickLook" ]) [@"old" writeToFile:file_in(first, name) atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    double t0 = clock_now();
    NSString *dir = join_two(a, b, first, second);
    Join j = join_of(a, b);
    check(dir.length > 0 && [dir.lastPathComponent isEqual:@"alike a.bloodshot"], @"two recordings become one in %.2f s", clock_now() - t0);
    if (!dir.length) return;
    NSString *screen = file_in(dir, @"screen.mov"), *camera = file_in(dir, @"camera.mov");

    double off, cam_off;
    bool right = follow_on(seen_in(screen, JOIN_X, JOIN_Y, JOIN_SIDE), seen_in(file_in(first, @"screen.mov"), JOIN_X, JOIN_Y, JOIN_SIDE), seen_in(file_in(second, @"screen.mov"), JOIN_X, JOIN_Y, JOIN_SIDE), j.at, j.at, &off);
    check(right && off < 0.0005, @"all %d pictures of both are there, at most %.3f ms off", 4 * 30 + 3 * 60, off * 1000);
    NSMutableData *both = [stored(file_in(first, @"screen.mov")) mutableCopy];
    [both appendData:stored(file_in(second, @"screen.mov"))];
    check([both isEqual:stored(screen)], @"not a byte of them was encoded again");
    right = follow_on(seen_in(camera, JOIN_X, JOIN_Y, 20), seen_in(file_in(first, @"camera.mov"), JOIN_X, JOIN_Y, 20), seen_in(file_in(second, @"camera.mov"), JOIN_X, JOIN_Y, 20), j.at + j.cam_b - j.cam, j.at - j.cam, &cam_off);
    check(right && cam_off < 0.0005, @"and those of both cameras, at most %.3f ms off", cam_off * 1000);
    double end = CMTimeGetSeconds([AVURLAsset assetWithURL:[NSURL fileURLWithPath:screen]].duration);
    check(fabs(end - j.to) < 0.001, @"it lasts %.3f s", end);

    // The microphone, and the beeps of the Mac.
    NSData *mic = track_of(screen, 1), *was_a = track_of(file_in(first, @"screen.mov"), 1), *was_b = track_of(file_in(second, @"screen.mov"), 1);
    double lag_a = lag_of(was_a, 0.5, mic, 0.5, 2), lag_b = lag_of(was_b, 0.5, mic, j.at + 0.5, 2), late = lag_of(was_a, 3.4, mic, 3.4, 0.5);
    check(fabs(lag_a) < 1 && fabs(lag_b) < 1 && fabs(late) < 1, @"the microphone is %.2f, %.2f and %.2f ms off at the beginning and end of the first and in the second", lag_a, late, lag_b);
    double loud = decibels(was_b, 0.5, 2.5), now = decibels(mic, j.at + 0.5, j.at + 2.5);
    check(fabs(loud - now) < 0.5, @"and as loud as it was (%.1f and %.1f dB)", loud, now);
    NSArray<NSNumber *> *beep = beeps_in(screen, 1000);
    double want[] = { 0, 1, 2, 3, j.at, j.at + 1, j.at + 2 }, worst = 0;
    if (beep.count == 7) for (int i = 0; i < 7; i++) worst = fmax(worst, fabs(beep[i].doubleValue - want[i]));
    check(beep.count == 7 && worst < 0.006, @"the sound of the Mac has its %lu beeps, at most %.1f ms off", beep.count, worst * 1000);

    // A click is a corner in the wave. The second difference shows it.
    const float *v = mic.bytes;
    double (^corner)(double, double) = ^(double from, double to) {
        double top = 0;
        for (size_t i = from * 48000 + 1; i < to * 48000 - 1; i++) top = fmax(top, fabs(v[i - 1] - 2 * v[i] + v[i + 1]));
        return top;
    };
    double usual = corner(3.85, 3.95), ends = corner(j.end - 0.02, j.end + 0.02), begins = corner(j.at - 0.02, j.at + 0.02);
    // A hard cut in this tone has 0.36.
    check(ends < 0.01 && begins < 0.01 && decibels(mic, j.end + 0.05, j.at - 0.05) < -70, @"no click where they meet (%.4f and %.4f, %.4f in the tone itself) and %.0f dB in between", ends, begins, usual, decibels(mic, j.end + 0.05, j.at - 0.05));

    NSString *list = [NSString stringWithContentsOfFile:file_in(dir, @"cursors.txt") encoding:NSUTF8StringEncoding error:NULL];
    NSArray *files = [[NSFileManager.defaultManager contentsOfDirectoryAtPath:dir error:NULL] sortedArrayUsingSelector:@selector(compare:)];
    NSArray *right_files = @[ @"camera.mov", @"cursor-0.png", @"cursor-1.png", @"cursors.txt", @"screen.mov", @"song.m4a" ];
    check([files isEqual:right_files] && [list isEqual:@"0 10 6 40 40\n1 10 6 40 40\n"], @"it has the pointer pictures of both, and what belongs to the edit of the first: %@", [files componentsJoinedByString:@", "]);

    // As the editor shows it. The camera fills the middle of the picture.
    lens_open(bytes(dir), strlen(dir.UTF8String), 2, j.cam, true, true);
    check(wait_ready(), @"it opens");
    Style s = bare();
    lens_style(&s);
    // The second plays before the first.
    Cut cuts[] = { { j.at, j.to, 1 }, { 0, j.end, 1 } };
    lay(cuts, 2, 60, 1, ^(Frame *f, uint32_t i) { f->cam_x = 0.5f, f->cam_y = 0.75f, f->cam_w = 0.4f, f->cam_h = 0.48f, f->cam_alpha = 1; });
    int wrong = 0, apart_by = 0;
    double moments[] = { 0, 0.1, 1.234, 2.95, 3.001, 3.25, 5, 6.9 };
    for (size_t i = 0; i < sizeof moments / sizeof *moments; i++) {
        Pixels p = still(moments[i], JOIN_W, JOIN_H);
        int number = 0, face = 0;
        for (int bit = 0; bit < BITS; bit++) {
            number = number << 1 | (px(p, JOIN_X + (bit + 0.5) * JOIN_SIDE, JOIN_Y + JOIN_SIDE / 2).g > 128);
            face = face << 1 | (px(p, JOIN_W * 0.3 + (JOIN_X + (bit + 0.5) * 20) * 0.8, JOIN_H * 0.51 + (JOIN_Y + 10) * 0.8).b > 128);
        }
        free(p.at);
        bool in_b = moments[i] < 3;
        double own = in_b ? moments[i] : moments[i] - 3;
        Half h = in_b ? b : a;
        int want_number = h.first + (int)floor(own * h.fps + 0.01), want_face = h.first + 1000 + MAX(0, (int)floor((own - h.cam_start) * JOIN_CAM + 0.01));
        wrong += number != want_number, apart_by += face != want_face;
        if (number != want_number || face != want_face) printf("      at %.3f: %d for %d, camera %d for %d\n", moments[i], number, want_number, face, want_face);
    }
    check(!wrong && !apart_by, @"with the second first, every moment shows its picture and the camera that goes with it (%d and %d wrong)", wrong, apart_by);
    Job job;
    export_to(in_folder(@"both.mp4"), (Export) { JOIN_W, JOIN_H, 60, HEVC, 0.8f }, &job);
    __block int frames = 0, bad = 0;
    NSData *out = seen_in(in_folder(@"both.mp4"), JOIN_X, JOIN_Y, JOIN_SIDE);
    for (; frames < (int)(out.length / sizeof(Seen)); frames++) {
        int is = ((const Seen *)out.bytes)[frames].number;
        bad += is != (frames < 180 ? 500 + frames : (frames - 180) / 2);
    }
    check(job.phase == DONE && frames == 420 && !bad, @"and an export has all %d frames, %d of them wrong", frames, bad);
    lens_close();

    // In its place.
    check(lens_swap(bytes(dir), strlen(dir.UTF8String), bytes(first), strlen(first.UTF8String)) && [[NSFileManager.defaultManager contentsOfDirectoryAtPath:first error:NULL] containsObject:@"cursor-1.png"] && [[NSFileManager.defaultManager contentsOfDirectoryAtPath:dir error:NULL] containsObject:@"faces.bin"], @"it takes the place of the first, which is whole where the new one was");
    NSString *room = dir.stringByDeletingLastPathComponent;
    [NSFileManager.defaultManager removeItemAtPath:dir error:NULL];
    lens_join_stop();
    lens_joined(&job);
    check(job.phase == IDLE && ![NSFileManager.defaultManager fileExistsAtPath:room], @"nothing is left behind");
}

// The second has another size, and its film other pictures in between.
static void join_fitted(void) {
    Half a = { @"wide", 2, -1, JOIN_W, JOIN_H, 30, 0, false }, b = { @"tall", 2, 1.0, 700, 1000, 30, 700, true };
    NSString *first = make_half(a), *second = make_half(b);
    NSString *dir = join_two(a, b, first, second);
    Join j = join_of(a, b);
    check(dir.length > 0, @"one of another size is joined");
    if (!dir.length) return;
    double k = JOIN_H / 1000.0, left = (JOIN_W - 700 * k) / 2, off;
    NSString *screen = file_in(dir, @"screen.mov");
    NSData *seen = seen_in(screen, JOIN_X, JOIN_Y, JOIN_SIDE), *head = [seen subdataWithRange:NSMakeRange(0, 60 * sizeof(Seen))];
    NSData *fitted = seen_in(screen, left + JOIN_X * k, JOIN_Y * k, JOIN_SIDE * k), *tail = [fitted subdataWithRange:NSMakeRange(60 * sizeof(Seen), fitted.length - 60 * sizeof(Seen))];
    NSMutableData *all = [head mutableCopy];
    [all appendData:tail];
    bool right = follow_on(all, seen_in(file_in(first, @"screen.mov"), JOIN_X, JOIN_Y, JOIN_SIDE), seen_in(file_in(second, @"screen.mov"), JOIN_X, JOIN_Y, JOIN_SIDE), j.at, j.at, &off);
    check(right && off < 0.0005, @"all pictures are there, at most %.3f ms off", off * 1000);
    __block Pixels last = {};
    read_film(screen, ^(CVPixelBufferRef p, double t) { free(last.at); last = pixels_copy(p); });
    RGB bar = px(last, left / 2, 400), other = px(last, JOIN_W - left / 2, 400), edge = px(last, left + 12, 780), top = px(last, JOIN_W / 2, 6);
    check(last.w == JOIN_W && last.h == JOIN_H && apart(bar, (RGB) {}) < 6 && apart(other, (RGB) {}) < 6 && apart(edge, (RGB) { 0x30, 0x60, 0xE0 }) < 12 && apart(top, (RGB) { 0x30, 0x60, 0xE0 }) < 12,
          @"it is whole, in the middle and on black (%d,%d,%d beside it, %d,%d,%d inside)", bar.r, bar.g, bar.b, edge.r, edge.g, edge.b);
    free(last.at);

    // Neither camera nor sound in the first.
    NSData *mic = track_of(screen, 1), *was = track_of(file_in(second, @"screen.mov"), 1);
    double lag = lag_of(was, 0.5, mic, j.at + 0.5, 1.4);
    check(fabs(lag) < 1 && decibels(mic, 0, j.at - 0.01) < -80, @"the sound of the second is %.2f ms off, and the first is silent", lag);
    lens_open(bytes(dir), strlen(dir.UTF8String), 2, j.cam, true, true);
    wait_ready();
    Style s = bare();
    lens_style(&s);
    Cut cuts[] = { { 0, j.end, 1 }, { j.at, j.to, 1 } };
    lay(cuts, 2, 60, 1, ^(Frame *f, uint32_t i) { f->cam_x = 0.5f, f->cam_y = 0.8f, f->cam_w = 0.2f, f->cam_h = 0.2f, f->cam_alpha = 1; });
    double moments[] = { 1.98, 2.01, 3.1, 3.9 };
    bool filmed[4], drawn[4];
    for (int i = 0; i < 4; i++) {
        Pixels p = still(moments[i], JOIN_W, JOIN_H);
        RGB c = px(p, JOIN_W / 2, JOIN_H * 0.8), beside = px(p, JOIN_X + 1, JOIN_Y - 20);
        filmed[i] = apart(c, (RGB) { 0xD0, 0x40, 0x40 }) < 25;
        drawn[i] = i ? apart(beside, (RGB) {}) < 6 : apart(beside, (RGB) { 0x20, 0xA0, 0x60 }) < 12;
        free(p.at);
    }
    check(!filmed[0] && !filmed[1] && filmed[2] && filmed[3], @"the camera shows once it runs, and never over the first");
    check(drawn[0] && drawn[1] && drawn[2] && drawn[3], @"both kinds of picture come out of one film");
    lens_close();

    // The other way round, the camera stops with the first.
    j = join_of(b, a);
    NSString *turned = join_two(b, a, second, first);
    lens_open(bytes(turned), strlen(turned.UTF8String), 2, j.cam, true, true);
    wait_ready();
    Cut back[] = { { 0, j.end, 1 }, { j.at, j.to, 1 } };
    s.aspect = 0.7f;
    lens_style(&s);
    lay(back, 2, 60, 1, ^(Frame *f, uint32_t i) { f->cam_x = 0.5f, f->cam_y = 0.8f, f->cam_w = 0.2f, f->cam_h = 0.2f, f->cam_alpha = 1; });
    Pixels with = still(1.95, 700, 1000), without = still(2.0, 700, 1000);
    check(apart(px(with, 350, 800), (RGB) { 0xD0, 0x40, 0x40 }) < 25 && apart(px(without, 350, 800), (RGB) {}) < 25, @"a camera that only the first has is gone with the first picture of the second");
    free(with.at), free(without.at);
    lens_close();
    lens_join_stop();
}

// As join.h has it, which brings names that this file has too.
@interface Pictures : NSObject
- (instancetype)initWithTrack:(AVAssetTrack *)track camera:(bool)camera shift:(double)shift from:(double)from like:(CMVideoFormatDescriptionRef)like quality:(float)quality;
- (CMSampleBufferRef)next;
@property(readonly) bool failed;
@end

// A film whose first picture came late, as movies have it, and that of a camera that took long to start.
static void join_late(void) {
    NSString *film = file_in(make_half((Half) { @"slow", 1, -1, JOIN_W, JOIN_H, 30, 0, false }), @"screen.mov");
    AVURLAsset *asset = [AVURLAsset assetWithURL:[NSURL fileURLWithPath:film]]; // A track does not keep it.
    AVAssetTrack *track = [asset tracksWithMediaType:AVMediaTypeVideo].firstObject;
    CMVideoFormatDescriptionRef other;
    CMVideoFormatDescriptionCreate(NULL, kCMVideoCodecType_HEVC, 640, 480, NULL, &other);
    CMVideoFormatDescriptionRef like[] = { (__bridge CMVideoFormatDescriptionRef)track.formatDescriptions.firstObject, other };
    for (int i = 0; i < 2; i++) {
        Pictures *p = [[Pictures alloc] initWithTrack:track camera:false shift:5 from:3 like:like[i] quality:0.5];
        double at[2] = {};
        int n = 0;
        for (CMSampleBufferRef s; (s = [p next]); CFRelease(s), n++) if (n < 2) at[n] = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(s));
        check(!p.failed && n == 30 && fabs(at[0] - 3) < 0.001 && fabs(at[1] - 5 - 1 / 30.0) < 0.001, @"a first picture that is 2 s late shows from the seam on, %s, and the next is in its place (%.3f and %.3f)", i ? "in another size" : "copied", at[0], at[1]);
    }
    for (int i = 0; i < 2; i++) {
        double late = i ? 2 : 0.3;
        Pictures *p = [[Pictures alloc] initWithTrack:track camera:true shift:5 from:5 - late like:like[0] quality:0.5];
        CMSampleBufferRef s = [p next];
        double at = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(s)), due = i ? 5 : 5 - late;
        check(fabs(at - due) < 0.001, @"a camera that begins %.1f s after the seam is there from %.3f on, due at %.3f", late, at, due);
        CFRelease(s);
    }
    CFRelease(other);
}

// A third one behind two that were joined.
static void join_more(void) {
    Half a = { @"one", 1.5, 0, JOIN_W, JOIN_H, 30, 0, true }, b = { @"two", 1, 0, JOIN_W, JOIN_H, 30, 200, true }, c = { @"three", 1, 0, JOIN_W, JOIN_H, 30, 400, true };
    NSString *first = make_half(a), *second = make_half(b), *third = make_half(c);
    NSString *made = join_two(a, b, first, second), *kept = in_folder(@"kept.bloodshot");
    rename(made.fileSystemRepresentation, kept.fileSystemRepresentation);
    Half both = { @"both", a.seconds + SEAM + b.seconds, 0, JOIN_W, JOIN_H, 30, 0, true };
    double off = 0;
    NSString *dir = join_two(both, c, kept, third);
    bool right = dir.length && follow_on(seen_in(file_in(dir, @"screen.mov"), JOIN_X, JOIN_Y, JOIN_SIDE), seen_in(file_in(kept, @"screen.mov"), JOIN_X, JOIN_Y, JOIN_SIDE), seen_in(file_in(third, @"screen.mov"), JOIN_X, JOIN_Y, JOIN_SIDE), both.seconds + SEAM, both.seconds + SEAM, &off);
    check(right && off < 0.0005, @"a third goes behind two (%.3f ms off)", off * 1000);
    double lag = lag_of(track_of(file_in(third, @"screen.mov"), 1), 0.2, track_of(file_in(dir, @"screen.mov"), 1), both.seconds + SEAM + 0.2, 0.7);
    double early = lag_of(track_of(file_in(first, @"screen.mov"), 1), 0.2, track_of(file_in(dir, @"screen.mov"), 1), 0.2, 1);
    check(fabs(lag) < 1 && fabs(early) < 1, @"and the sound does not wander (%.2f and %.2f ms)", early, lag);
    lens_join_stop();
}

// Where the system makes room for what is to replace something. What a kill leaves there it empties itself.
static NSString *rooms(void) {
    NSURL *one = [NSFileManager.defaultManager URLForDirectory:NSItemReplacementDirectory inDomain:NSUserDomainMask appropriateForURL:[NSURL fileURLWithPath:folder] create:YES error:NULL];
    [NSFileManager.defaultManager removeItemAtURL:one error:NULL];
    return one.path.stringByDeletingLastPathComponent;
}

static NSArray<NSString *> *rooms_with(NSString *name) {
    NSMutableArray *found = [NSMutableArray array];
    NSString *all = rooms();
    for (NSString *room in [NSFileManager.defaultManager contentsOfDirectoryAtPath:all error:NULL])
        if ([NSFileManager.defaultManager fileExistsAtPath:file_in(file_in(all, room), name)]) [found addObject:file_in(all, room)];
    return found;
}

static NSData *print_of(NSString *dir) {
    NSMutableData *all = [NSMutableData data];
    for (NSString *name in [[NSFileManager.defaultManager contentsOfDirectoryAtPath:dir error:NULL] sortedArrayUsingSelector:@selector(compare:)]) {
        [all appendData:[name dataUsingEncoding:NSUTF8StringEncoding]];
        [all appendData:[NSData dataWithContentsOfFile:file_in(dir, name)] ?: NSData.data];
    }
    return all;
}

// What goes wrong leaves both as they were.
static void join_trouble(void) {
    Half a = { @"sound", 2, 0, JOIN_W, JOIN_H, 30, 0, true }, b = { @"torn", 6, 0, JOIN_W, JOIN_H, 30, 100, true };
    NSString *first = make_half(a), *second = make_half(b), *film = file_in(second, @"screen.mov");
    NSData *was = print_of(first);
    Join where = join_of(a, b);
    lens_join(&where, bytes(first), strlen(first.UTF8String), bytes(second), strlen(second.UTF8String));
    lens_join_stop();
    Job j;
    lens_joined(&j);
    int (^left)(void) = ^{ return (int)(rooms_with(@"sound.bloodshot").count + rooms_with(@"small.bloodshot").count); };
    spin(5, ^bool { return left() == 0; });
    check(j.phase == IDLE && left() == 0, @"one that is stopped leaves nothing");

    // Zeros over the pictures are found by whoever decodes them, so they go along. A file that ends too soon does not.
    truncate(film.fileSystemRepresentation, [NSFileManager.defaultManager attributesOfItemAtPath:film error:NULL].fileSize / 2);
    NSData *broken = print_of(second);
    NSString *dir = join_two(a, b, first, second);
    check(!dir.length && [last_error() containsString:@"“torn” can't be read"] && [print_of(first) isEqual:was] && [print_of(second) isEqual:broken] && left() == 0, @"one that cannot be read changes nothing: “%@”", last_error());

    // Nor may the camera be left out without a word.
    Half c = { @"blind", 2, 0, JOIN_W, JOIN_H, 30, 200, true };
    NSString *blind = make_half(c), *face = file_in(blind, @"camera.mov");
    truncate(face.fileSystemRepresentation, [NSFileManager.defaultManager attributesOfItemAtPath:face error:NULL].fileSize / 2);
    dir = join_two(a, c, first, blind);
    check(!dir.length && [last_error() containsString:@"“blind” can't be read"] && left() == 0, @"one without a readable camera is not joined: “%@”", last_error());

    // Nor a camera or a sound that the recording says it has, when its film is gone or has less in it. Of either one.
    Half whole = { @"whole", 2, 0, JOIN_W, JOIN_H, 30, 200, true }, less = { @"less", 2, -1, JOIN_W, JOIN_H, 30, 0, false };
    NSString *all = make_half(whole), *part = make_half(less);
    struct { NSString *says; bool filmed, system, mic; } missing[] = {
        { @"The film of the camera is missing from “less”", true, false, false },
        { @"The sound of the Mac is missing from “less”", false, true, false },
        { @"The sound of the microphone is missing from “less”", false, false, true },
    };
    was = print_of(all), broken = print_of(part);
    for (int i = 0; i < 6; i++) {
        bool before = i % 2;
        where = before ? join_of(less, whole) : join_of(whole, less);
        *(before ? &where.filmed_a : &where.filmed_b) = missing[i / 2].filmed;
        *(before ? &where.system_a : &where.system_b) = missing[i / 2].system;
        *(before ? &where.mic_a : &where.mic_b) = missing[i / 2].mic;
        NSString *front = before ? part : all, *behind = before ? all : part;
        lens_join(&where, bytes(front), strlen(front.UTF8String), bytes(behind), strlen(behind.UTF8String));
        j = join_wait();
        bool refused = j.phase == FAILED && [last_error() hasPrefix:missing[i / 2].says];
        check(refused && [print_of(all) isEqual:was] && [print_of(part) isEqual:broken] && !rooms_with(@"whole.bloodshot").count && !rooms_with(@"less.bloodshot").count, @"what is missing in the %s stops it: “%@”", before ? "first" : "second", refused ? last_error() : @"");
        lens_join_stop();
    }
    was = print_of(first);

    // Once it was swapped, the first alone lies where the new one was made. Stop must not delete that.
    Half d = { @"small", 1, -1, JOIN_W, JOIN_H, 30, 0, false };
    NSString *alone = make_half(d), *there = in_folder(@"there.bloodshot");
    [NSFileManager.defaultManager copyItemAtPath:alone toPath:there error:NULL];
    was = print_of(there);
    dir = join_two(d, d, there, alone);
    NSString *list = file_in(dir, @"cursors.txt");
    chmod(list.fileSystemRepresentation, 0);
    bool refused = !lens_swap(bytes(dir), strlen(dir.UTF8String), bytes(there), strlen(there.UTF8String));
    check(refused && [print_of(there) isEqual:was], @"what is not surely on the disk takes nobody's place: “%@”", last_error());
    chmod(list.fileSystemRepresentation, 0644);
    NSData *made = print_of(dir);
    bool swapped = lens_swap(bytes(dir), strlen(dir.UTF8String), bytes(there), strlen(there.UTF8String));
    lens_join_stop();
    check(swapped && [print_of(there) isEqual:made] && [print_of(dir) isEqual:was], @"the first alone is there after the swap, whatever is stopped");
    [NSFileManager.defaultManager removeItemAtPath:dir.stringByDeletingLastPathComponent error:NULL];
    was = print_of(first);

    // A disk that goes away in the middle ends it.
    NSString *image = in_folder(@"gone.dmg"), *disk = in_folder(@"gone");
    bool (^run)(NSString *) = ^bool (NSString *line) {
        NSTask *t = [NSTask launchedTaskWithExecutableURL:[NSURL fileURLWithPath:@"/bin/sh"] arguments:@[ @"-c", line ] error:NULL terminationHandler:nil];
        [t waitUntilExit];
        return t.terminationStatus == 0;
    };
    run([NSString stringWithFormat:@"hdiutil create -quiet -size 400m -fs APFS -volname ShotGone '%@' && hdiutil attach -quiet -nobrowse -mountpoint '%@' '%@'", image, disk, image]);
    NSString *away = file_in(disk, @"small.bloodshot");
    [NSFileManager.defaultManager copyItemAtPath:alone toPath:away error:NULL];
    // Of another size, so that it is encoded and takes a while.
    Half l = { @"long", 12, -1, 2560, 1600, 60, 0, false };
    NSString *slow = make_half(l);
    where = join_of(d, l);
    lens_join(&where, bytes(away), strlen(away.UTF8String), bytes(slow), strlen(slow.UTF8String));
    spin(20, ^bool { Job j; lens_joined(&j); return j.phase != WORKING || j.progress > 0.02; });
    lens_joined(&j);
    float far = j.progress;
    bool pulled = j.phase == WORKING && run([NSString stringWithFormat:@"hdiutil detach -quiet -force '%@'", disk]);
    double t0 = clock_now();
    j = join_wait();
    check(pulled && j.phase == FAILED && clock_now() - t0 < 10, @"a disk that goes away at %.0f %% ends it %.1f s later: “%@”", far * 100, clock_now() - t0, last_error());
    lens_join_stop();

    // A disk with 40 MB.
    image = in_folder(@"small.dmg");
    NSTask *t = [NSTask launchedTaskWithExecutableURL:[NSURL fileURLWithPath:@"/bin/sh"] arguments:@[ @"-c", [NSString stringWithFormat:@"hdiutil create -quiet -size 40m -fs APFS -volname ShotJoin '%@' && hdiutil attach -quiet -nobrowse -mountpoint '%@' '%@'", image, in_folder(@"disk"), image] ] error:NULL terminationHandler:nil];
    [t waitUntilExit];
    NSString *small = [in_folder(@"disk") stringByAppendingPathComponent:@"small.bloodshot"];
    [NSFileManager.defaultManager copyItemAtPath:first toPath:small error:NULL];
    dir = join_two(a, a, small, first);
    check(!dir.length && [last_error() hasPrefix:@"The disk is too full"] && [print_of(small) isEqual:was], @"a full disk is known before: “%@”", last_error());
    t = [NSTask launchedTaskWithExecutableURL:[NSURL fileURLWithPath:@"/usr/bin/hdiutil"] arguments:@[ @"detach", @"-quiet", @"-force", in_folder(@"disk") ] error:NULL terminationHandler:nil];
    [t waitUntilExit];
    lens_join_stop();
}

static const Half brief = { @"brief", 2, 0, JOIN_W, JOIN_H, 30, 0, true };

// Makes one of brief.bloodshot and itself in FOLDER, puts it in the place of there.bloodshot and waits to be killed.
static void join_until_killed(NSString *root) {
    NSString *from = file_in(root, @"brief.bloodshot"), *to = file_in(root, @"there.bloodshot"), *dir = join_two(brief, brief, from, from);
    [@"{}" writeToFile:file_in(dir, @"take.json") atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    lens_swap(bytes(dir), strlen(dir.UTF8String), bytes(to), strlen(to.UTF8String));
    sleep(10);
}

static void join_killed(void) {
    NSFileManager *files = NSFileManager.defaultManager;
    NSString *from = make_half(brief), *to = in_folder(@"there.bloodshot");
    [@"{}" writeToFile:file_in(from, @"take.json") atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    int whole = 0, swapped = 0;
    enum { TIMES = 24 };
    for (int i = 0; i < TIMES; i++) @autoreleasepool {
        [files removeItemAtPath:to error:NULL];
        [files copyItemAtPath:from toPath:to error:NULL];
        NSTask *t = [NSTask launchedTaskWithExecutableURL:[NSURL fileURLWithPath:NSProcessInfo.processInfo.arguments[0]] arguments:@[ @"joining", folder ] error:NULL terminationHandler:nil];
        // From before its first file is there until after the swap.
        usleep(100000 + i * 25000);
        kill(t.processIdentifier, SIGKILL);
        [t waitUntilExit];
        [files removeItemAtPath:[NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"bloodshot-compose-%d", t.processIdentifier]] error:NULL];
        double seconds = CMTimeGetSeconds([AVURLAsset assetWithURL:[NSURL fileURLWithPath:file_in(to, @"screen.mov")]].duration);
        size_t pictures = seen_in(file_in(to, @"screen.mov"), JOIN_X, JOIN_Y, JOIN_SIDE).length / sizeof(Seen), faces = seen_in(file_in(to, @"camera.mov"), JOIN_X, JOIN_Y, 20).length / sizeof(Seen);
        bool both = pictures == 120;
        whole += [files fileExistsAtPath:file_in(to, @"take.json")] && (both || pictures == 60) && faces == pictures && fabs(seconds - (both ? 4 + SEAM : 2)) < 0.01;
        swapped += both;
    }
    check(whole == TIMES && swapped > 0 && swapped < TIMES, @"killed %d times on the way, the recording was whole each time (%d times the new one)", TIMES, swapped);
    for (NSString *room in rooms_with(@"brief.bloodshot")) [files removeItemAtPath:room error:NULL];
}

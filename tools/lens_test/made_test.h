// The parts of compose_test.m for what lens makes from a recording in the background.

static NSData *speech(void) { return sound_of(@"build/speech.wav"); }

// A take with a voice in a noisy room on its microphone, 14 dB quieter after a pause, and a shout about every second.
static void write_spoken(void) {
    NSMutableData *said = [speech() mutableCopy];
    float *v = said.mutableBytes, low = 0;
    size_t n = said.length / sizeof *v;
    srand48(7);
    for (size_t i = 0; i < n; i++) {
        low += 0.06 * (drand48() - 0.5 - low);
        v[i] = v[i] * (i < 7 * 48000 ? 0.3 : 0.06) * (i % 52800 < 2880 ? 8 : 1) + 0.13 * low + 0.006 * (drand48() - 0.5) + 0.004 * sin(2 * M_PI * 100 * i / 48000);
    }
    spoken = v;
    Pixels black = pixels_new(320, 200);
    write_film(@"screen.mov", black, 12 * 30, 30, true, 1, ^(Pixels p, int i) {});
    free(black.at);
    spoken = NULL;
}

static double decibels(NSData *sound, double from, double to) {
    const float *v = sound.bytes;
    double sum = 0;
    for (size_t i = from * 48000; i < to * 48000; i++) sum += v[i] * v[i];
    return 10 * log10(sum / ((to - from) * 48000) + 1e-12);
}

// What ffmpeg hears in a file: the integrated loudness and the true peak.
static void judge(NSString *path, double *loudness, double *peak) {
    NSTask *t = [NSTask new];
    t.launchPath = @"/bin/sh";
    t.arguments = @[ @"-c", [NSString stringWithFormat:@"PATH=/opt/homebrew/bin:/usr/local/bin:$PATH ffmpeg -hide_banner -nostats -i '%@' -af ebur128=peak=true -f null - 2>&1 | awk '$1==\"I:\"{i=$2} $1==\"Peak:\"{p=$2} END{print i, p}'", path] ];
    t.standardOutput = [NSPipe pipe];
    [t launch];
    NSString *said = [[NSString alloc] initWithData:[[t.standardOutput fileHandleForReading] readDataToEndOfFile] encoding:NSUTF8StringEncoding];
    sscanf(said.UTF8String, "%lf %lf", loudness, peak);
}

static void clean_voice(void) {
    NSString *before = take_folder, *with = in_folder(@"spoken");
    [NSFileManager.defaultManager createDirectoryAtPath:with withIntermediateDirectories:YES attributes:nil error:NULL];
    take_folder = with;
    write_spoken();
    lens_open(bytes(with), strlen(with.UTF8String), 2, 0, true, true);
    wait_ready();
    Style s = bare();
    lens_style(&s);
    Cut whole = { 0, 12, 1 };
    lay(&whole, 1, 30, 0, NULL);
    lens_cut(&whole, 1, 0, 1);
    Export small = { .w = 320, .h = 200, .fps = 30, .codec = HEVC, .quality = 0.5 };
    Job j;
    export_to(in_folder(@"noisy.mp4"), small, &j);
    static float recorded[120], cleaned[120];
    spin(5, ^bool { return lens_wave(1, recorded, 120); });
    lens_cleaned(&j);
    check(j.phase == IDLE, @"nothing is cleaned before it is asked for");

    lens_clean(true);
    lens_cleaned(&j);
    check(j.phase == WORKING, @"cleaning begins");
    // Asked for at once, so it has to wait.
    double t0 = clock_now();
    export_to(in_folder(@"clean.mp4"), small, &j);
    lens_cleaned(&j);
    check(j.phase == DONE && j.progress == 1 && j.bytes > 0, @"an export waits for it (%.2f s, the voice is %.1f MB a minute)", clock_now() - t0, j.bytes / 12.0 * 60 / 1e6);

    NSData *was = sound_of(in_folder(@"noisy.mp4")), *is = sound_of(in_folder(@"clean.mp4")), *said = speech();
    double room = decibels(was, 6.5, 8), left = decibels(is, 6.5, 8);
    check(room > -50 && left < -75, @"the room is at %.0f dB before and %.0f dB after", room, left);
    double loudness = 0, peak = 0, loud = decibels(is, 0.5, 5.5), quiet = decibels(is, 9, 11.8);
    judge(in_folder(@"clean.mp4"), &loudness, &peak);
    check(fabs(loudness + 16) < 1 && peak <= -1, @"it comes out at %.1f LUFS with peaks at %.1f dB", loudness, peak);
    check(fabs(loud - quiet) < 3, @"speech %.0f dB apart is %.1f dB apart after", decibels(was, 0.5, 5.5) - decibels(was, 9, 11.8), loud - quiet);
    const float *a = said.bytes, *b = is.bytes;
    int best = 0;
    double top = 0;
    for (int lag = -2400; lag <= 2400; lag += 4) {
        double sum = 0;
        for (size_t i = 48000; i < 4 * 48000; i += 3) sum += a[i] * b[i + lag];
        if (sum > top) top = sum, best = lag;
    }
    check(abs(best) < 240, @"the voice is %.1f ms from where it was spoken", best / 48.0);

    spin(5, ^bool { return lens_wave(1, cleaned, 120) && cleaned[72] < 0.02; });
    check(recorded[72] > 0.05 && cleaned[72] < 0.02 && cleaned[100] > 1.5 * recorded[100], @"its wave goes from %.2f to %.2f in the pause and from %.2f to %.2f in the quiet words", recorded[72], cleaned[72], recorded[100], cleaned[100]);

    // What the player plays, and what it goes back to.
    Method m = class_getInstanceMethod(AVPlayer.class, @selector(setRate:time:atHostTime:));
    set_rate = (void *)method_setImplementation(m, (IMP)catch_rate);
    NSString *(^source)(void) = ^{
        AVComposition *c = (AVComposition *)caught.currentItem.asset;
        return [c.tracks.lastObject segments].firstObject.sourceURL.lastPathComponent;
    };
    Play p;
    lens_play(true);
    spin(2, ^bool { Play q; lens_player(&q); lens_preview(320, 200); return q.at > 0.2; });
    NSString *on = source();
    lens_clean(false);
    spin(0.5, ^bool { Play q; lens_player(&q); return false; });
    lens_player(&p);
    check([on isEqual:@"voice.m4a"] && [source() isEqual:@"screen.mov"] && p.playing && p.at > 0.5, @"playing uses %@, and %@ once that is off, without a stop", on, source());
    lens_play(false);
    method_setImplementation(m, (IMP)set_rate);

    lens_open(bytes(with), strlen(with.UTF8String), 2, 0, true, true);
    lens_clean(true);
    wait_ready();
    lens_cleaned(&j);
    check(j.phase == DONE, @"it is there at once the next time");

    // The take gets another name while its voice is being made, and another take gets its old one.
    NSFileManager *files = NSFileManager.defaultManager;
    NSString *moved = in_folder(@"renamed"), *torn = in_folder(@"torn");
    lens_close();
    [files removeItemAtPath:in_take(@"voice.m4a") error:NULL];
    [files copyItemAtPath:with toPath:torn error:NULL];
    lens_open(bytes(with), strlen(with.UTF8String), 2, 0, true, true);
    lens_clean(true);
    wait_ready();
    lens_cleaned(&j);
    lens_close();
    bool early = j.phase == WORKING;
    rename(with.fileSystemRepresentation, moved.fileSystemRepresentation);
    [files createDirectoryAtPath:with withIntermediateDirectories:YES attributes:nil error:NULL];
    NSString *arrived = [moved stringByAppendingPathComponent:@"voice.m4a"];
    spin(20, ^bool { return [files fileExistsAtPath:arrived]; });
    check(early && [files fileExistsAtPath:arrived] && [files contentsOfDirectoryAtPath:with error:NULL].count == 0, @"it follows its take to a new name and leaves the next take with the old one alone");

    // A recording whose second half cannot be read any more once it is open.
    lens_open(bytes(torn), strlen(torn.UTF8String), 2, 0, true, true);
    wait_ready();
    lay(&whole, 1, 30, 0, NULL);
    lens_cut(&whole, 1, 0, 1);
    NSString *film = [torn stringByAppendingPathComponent:@"screen.mov"];
    truncate(film.fileSystemRepresentation, [files attributesOfItemAtPath:film error:NULL].fileSize / 2);
    lens_clean(true);
    export_to(in_folder(@"torn.mp4"), small, &j);
    check(j.phase == FAILED && ![files fileExistsAtPath:[torn stringByAppendingPathComponent:@"voice.m4a"]] && ![files fileExistsAtPath:in_folder(@"torn.mp4")], @"a voice that cannot be read to its end is not taken for silence: “%@”", last_error());
    take_folder = before;
}

// The person cut out of the camera. The camera film shows the drawn person, whose true outline is known.

#import "person.h"

enum { PERSON_W = 1920, PERSON_H = 1080, FIRST = 100 };

static CVPixelBufferRef person_at(int64_t frame) {
    static CVPixelBufferPoolRef pool;
    if (!pool) CVPixelBufferPoolCreate(NULL, NULL, (__bridge CFDictionaryRef)@{
        (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange), (id)kCVPixelBufferWidthKey: @(PERSON_W), (id)kCVPixelBufferHeightKey: @(PERSON_H),
        (id)kCVPixelBufferIOSurfacePropertiesKey: @{}, (id)kCVPixelBufferMetalCompatibilityKey: @YES }, &pool);
    CVPixelBufferRef b;
    CVPixelBufferPoolCreatePixelBuffer(NULL, pool, &b);
    draw_person(b, frame);
    return b;
}

// `seconds` of the person from picture `first` on, as the recorder writes its camera.
static void write_person(int64_t first, int seconds) {
    AVAssetWriter *w = [AVAssetWriter assetWriterWithURL:[NSURL fileURLWithPath:in_take(@"camera.mov")] fileType:AVFileTypeQuickTimeMovie error:NULL];
    AVAssetWriterInput *v = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:@{
        AVVideoCodecKey: AVVideoCodecTypeHEVC, AVVideoWidthKey: @(PERSON_W), AVVideoHeightKey: @(PERSON_H),
        AVVideoColorPropertiesKey: @{ AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2 },
        AVVideoCompressionPropertiesKey: @{ AVVideoAverageBitRateKey: @12e6, AVVideoAllowFrameReorderingKey: @NO } }];
    AVAssetWriterInputPixelBufferAdaptor *a = [AVAssetWriterInputPixelBufferAdaptor assetWriterInputPixelBufferAdaptorWithAssetWriterInput:v sourcePixelBufferAttributes:nil];
    [w addInput:v];
    [w startWriting];
    [w startSessionAtSourceTime:kCMTimeZero];
    for (int i = 0; i < seconds * PERSON_FPS; i++) @autoreleasepool {
        while (!v.readyForMoreMediaData) usleep(500);
        CVPixelBufferRef b = person_at(first + i);
        [a appendPixelBuffer:b withPresentationTime:CMTimeMake(i, PERSON_FPS)];
        CVPixelBufferRelease(b);
    }
    [v markAsFinished];
    __block bool closed = false;
    [w finishWritingWithCompletionHandler:^{ closed = true; }];
    spin(60, ^{ return closed; });
}

static double to_light(int v) { return v <= 10 ? v / 255.0 / 12.92 : pow((v / 255.0 + 0.055) / 1.055, 2.4); }

static blood_f32x4 person_tone;

// The camera on the whole of a canvas of `backdrop`, `back` as in `Style.cam_back`.
static void show_person(uint32_t back, uint32_t backdrop) {
    Style s = bare();
    s.aspect = 16 / 9.0f;
    s.card = (blood_f32x4) { 3, 3, 0.1f, 0.1f };
    s.bg0 = rgb(backdrop);
    s.cam_back = back;
    s.cam_tone = person_tone;
    lens_style(&s);
}

static Pixels person_shown(uint32_t back, uint32_t backdrop, double t) {
    show_person(back, backdrop);
    Pixels p = still(t, PERSON_W, PERSON_H);
    if (getenv("SHOW")) pixels_save(p, [NSString stringWithFormat:@"%s/%u-%06x-%.0f.png", getenv("SHOW"), back, backdrop, t * 30]);
    return p;
}

// How much of each pixel is covered, from the same picture on white and on black.
static float *coverage(Pixels white, Pixels black) {
    float *a = malloc(PERSON_W * PERSON_H * sizeof *a);
    for (int i = 0; i < PERSON_W * PERSON_H; i++) a[i] = 1 - (to_light(white.at[4 * i + 1]) - to_light(black.at[4 * i + 1]));
    return a;
}

static uint8_t *true_outline(int64_t frame) {
    uint8_t *out = malloc(PERSON_W * PERSON_H);
    CVPixelBufferRef b = person_at(frame);
    outline_person(b, out, PERSON_W, PERSON_H, 1, 0);
    CVPixelBufferRelease(b);
    return out;
}

static void cut_out(void) {
    lens_close();
    NSString *before = take_folder, *with = in_folder(@"person");
    [NSFileManager.defaultManager createDirectoryAtPath:with withIntermediateDirectories:YES attributes:nil error:NULL];
    take_folder = with;
    enum { SECONDS = 4 };
    Pixels grey = pixels_new(640, 360);
    write_film(@"screen.mov", grey, SECONDS * 30, 30, false, 1, ^(Pixels p, int i) {});
    free(grey.at);
    write_person(FIRST, SECONDS);
    void (^open)(void) = ^{
        lens_open(bytes(with), strlen(with.UTF8String), 2, 0, false, false);
        wait_ready();
        Cut whole = { 0, SECONDS, 1 };
        lay(&whole, 1, 30, 0, ^(Frame *f, uint32_t i) { f->cam_x = f->cam_y = 0.5f, f->cam_w = f->cam_h = 1, f->cam_alpha = 1; });
    };
    open();
    Job j;
    show_person(0, 0x000000);
    free(keep_newest(960, 540).at);
    lens_matte(&j);
    check(j.phase == IDLE, @"no masks are made while the room is kept");

    // The preview goes from the whole camera to the person without anything in between.
    lens_seek(2);
    free(keep_newest(960, 540).at);
    show_person(2, 0x000000);
    double t0 = clock_now();
    __block int odd = 0;
    spin(20, ^bool {
        uint64_t b = lens_preview(960, 540);
        if (!b) return false;
        Pixels p = pixels_copy((CVPixelBufferRef)b);
        bool gone = px(p, 20, 20).r < 4;
        odd += !gone;
        free(p.at);
        return gone;
    });
    lens_matte(&j);
    double first = clock_now() - t0;
    check(first < 2 && j.phase == WORKING && odd <= 1, @"the preview shows the person alone after %.0f ms, with %.0f%% of the masks made", first * 1000, j.progress * 100);

    // One mask by itself against the true outline.
    Pixels on_white = person_shown(2, 0xFFFFFF, 1), on_black = person_shown(2, 0x000000, 1), kept = person_shown(0, 0, 1);
    float *a = coverage(on_white, on_black);
    uint8_t *truth = true_outline(FIRST + 30);
    double inside = 0, outside = 0, rim = 0, halo = 0, worst_in = 0, worst_out = 0;
    int in = 0, out = 0, edge = 0, around = 0;
    for (int y = 12; y < PERSON_H - 12; y++) for (int x = 12; x < PERSON_W - 12; x++) {
        int i = y * PERSON_W + x, t = truth[i];
        bool all = true, none = true;
        for (int k = 0; k < 8; k++) {
            int q = truth[i + (int[]) { -10, 10, 0, 0, -7, -7, 7, 7 }[k] + (int[]) { 0, 0, -10, 10, -7, 7, -7, 7 }[k] * PERSON_W];
            all &= q > 250, none &= q < 5;
        }
        if (all && t > 250) inside += 1 - a[i], worst_in = fmax(worst_in, 1 - a[i]), in++;
        else if (none && t < 5) outside += a[i], worst_out = fmax(worst_out, a[i]), out++;
        else {
            rim += fabs(a[i] - t / 255.0), edge++;
            // Around the dark hair, before a wall that is five times as light. On black all light left is the wall's.
            if (y < 420 && t < 250) halo += to_light(on_black.at[4 * i + 1]), around++;
        }
    }
    check(inside / in < 0.002 && outside / out < 0.002, @"the person is whole and the room is gone (%.3f%% missing, %.3f%% left, at worst %.2f and %.2f)", 100 * inside / in, 100 * outside / out, worst_in, worst_out);
    check(rim / edge < 0.06, @"within 10 pixels of the outline the cover is off by %.3f", rim / edge);
    check(halo / around < 0.03, @"no light from the wall around the hair (%.4f, the wall is %.2f)", halo / around, to_light(px(kept, 700, 300).g));

    // The room blurred: the person as they were, and nothing of them in the blur.
    Pixels blurred = person_shown(1, 0, 1);
    double same = 0, sharp = 0, soft = 0, glow = 0;
    int counted = 0, near = 0;
    for (int y = 12; y < PERSON_H - 12; y++) for (int x = 12; x < PERSON_W - 12; x++) {
        int i = y * PERSON_W + x;
        if (truth[i] > 250 && truth[i - 12] > 250 && truth[i + 12] > 250 && truth[i - 12 * PERSON_W] > 250) same += abs(kept.at[4 * i + 1] - blurred.at[4 * i + 1]), counted++;
        if (x < 420) sharp += pow(kept.at[4 * i + 1] - kept.at[4 * i + 5], 2), soft += pow(blurred.at[4 * i + 1] - blurred.at[4 * i + 5], 2);
        // Beside the crown of the head, from 12 to 24 pixels away.
        if (y < 380 && y > 260 && truth[i] == 0 && x > 700 && x < 1200 && truth[i + (x < 960 ? 24 : -24)] > 250 && truth[i + (x < 960 ? 12 : -12)] < 5)
            glow += to_light(blurred.at[4 * i + 1]) / to_light(kept.at[4 * i + 1]), near++;
    }
    check(same / counted < 1.5, @"before a blurred room the person is as recorded (off by %.2f of 255)", same / counted);
    check(soft < 0.05 * sharp, @"the room is soft (%.1f%% of its detail is left)", 100 * soft / sharp);
    check(near > 500 && fabs(glow / near - 1) < 0.12, @"the hair casts no glow on the wall (%.2f of its light)", glow / near);

    // A look changes the person the same with and without the room.
    person_tone = (blood_f32x4) { 0.4f, 0.4f, 0.2f, 0.5f };
    Pixels rosy[3];
    for (uint32_t back = 0; back < 3; back++) rosy[back] = person_shown(back, 0xFFFFFF, 1);
    person_tone = (blood_f32x4) {};
    double unlike[3] = {}, changed_by = 0;
    int within = 0;
    for (int i = 0; i < PERSON_W * PERSON_H; i += 7) if (a[i] > 0.999 && truth[i] == 255) {
        for (int k = 0; k < 3; k++) for (int back = 1; back < 3; back++) unlike[back] += abs(rosy[back].at[4 * i + k] - rosy[0].at[4 * i + k]) / 3.0;
        changed_by += abs(rosy[0].at[4 * i + 2] - kept.at[4 * i + 2]), within++;
    }
    check(unlike[1] / within < 1.5 && unlike[2] / within < 1.5 && changed_by / within > 8, @"a look colours the person alike before a blurred room and without one (off by %.2f and %.2f, it changes %.0f)", unlike[1] / within, unlike[2] / within, changed_by / within);
    for (int back = 0; back < 3; back++) free(rosy[back].at);

    // The whole film.
    spin(60, ^bool { Job k; lens_matte(&k); return k.phase != WORKING; });
    lens_matte(&j);
    double took = clock_now() - t0;
    check(j.phase == DONE && j.bytes > 0, @"all %d masks are there after %.1f s, %.1f MB a minute", SECONDS * PERSON_FPS, took, j.bytes / 1e6 * 60 / SECONDS);
    Pixels again = person_shown(2, 0x000000, 1);
    check(psnr(on_black, again) > 34, @"the film shows what the single mask showed (%.0f dB)", psnr(on_black, again));

    // Edges that tremble. The change from one mask to the next against the change of the true outline.
    __block uint8_t *last = NULL, *was = NULL;
    __block double tremble = 0, moved = 0;
    __block int n = 0;
    read_film(in_take(@"mask.mov"), ^(CVPixelBufferRef b, double t) {
        if (n > 40) { n++; return; }
        Pixels p = pixels_copy(b);
        uint8_t *now = true_outline(FIRST + n);
        if (last) for (int i = 0; i < PERSON_W * PERSON_H; i += 3) {
            int real = now[i] - was[i], seen = p.at[4 * i + 1] - last[4 * i + 1];
            tremble += abs(seen - real) / 255.0, moved += abs(real) / 255.0;
        }
        free(last), free(was);
        last = p.at, was = now;
        n++;
    });
    free(last), free(was);
    check(n == SECONDS * PERSON_FPS && tremble < 1.2 * moved, @"%d masks, whose edges tremble by %.2f of what they move", n, tremble / moved);

    // An export that begins before there are any.
    lens_close();
    [NSFileManager.defaultManager removeItemAtPath:in_take(@"mask.mov") error:NULL];
    open();
    show_person(2, 0x2040FF);
    export_to(in_folder(@"alone.mp4"), (Export) { .w = 960, .h = 540, .fps = 30, .codec = HEVC, .quality = 0.5 }, &j);
    __block int frames = 0, bad = 0;
    read_film(in_folder(@"alone.mp4"), ^(CVPixelBufferRef b, double t) {
        Pixels p = pixels_copy(b);
        RGB wall = px(p, 60, 60), jumper = px(p, 480, 520);
        bad += !(wall.b > 200 && wall.r < 60 && jumper.b < 160);
        frames++;
        free(p.at);
    });
    check(j.phase == DONE && frames == SECONDS * 30 && bad == 0, @"an export waits for them: %d frames, %d with the room in it", frames, bad);

    open();
    show_person(1, 0);
    lens_player(&(Play) {});
    lens_matte(&j);
    check(j.phase == DONE, @"they are there at once the next time");

    // Masks that cannot be read are made again.
    lens_close();
    spoil(in_take(@"mask.mov"), 30, 90, PERSON_FPS);
    open();
    show_person(2, 0x2040FF);
    export_to(in_folder(@"spoiled.mp4"), (Export) { .w = 960, .h = 540, .fps = 30, .codec = HEVC, .quality = 0.5 }, &j);
    frames = bad = 0;
    read_film(in_folder(@"spoiled.mp4"), ^(CVPixelBufferRef b, double t) {
        Pixels p = pixels_copy(b);
        RGB wall = px(p, 60, 60);
        bad += !(wall.b > 200 && wall.r < 60);
        frames++;
        free(p.at);
    });
    check(j.phase == DONE && frames == SECONDS * 30 && bad == 0, @"with a third of the masks damaged, %d of %d frames show the room", bad, frames);
    free(on_white.at), free(on_black.at), free(kept.at), free(blurred.at), free(again.at), free(a), free(truth);
    take_folder = before;
}

// Pictures a second and the longest wait for one, while `seconds` play.
static void pace(double seconds, double *rate, double *longest) {
    lens_seek(1);
    lens_play(true);
    Play p;
    spin(2, ^bool { Play q; lens_player(&q); lens_preview(1280, 800); return q.at > 1.1; });
    double start = clock_now(), last = start;
    int shown = 0;
    *longest = 0;
    while (clock_now() - start < seconds) {
        lens_player(&p);
        if (lens_preview(1280, 800)) shown++, *longest = fmax(*longest, clock_now() - last), last = clock_now();
        spin(0.003, NULL);
    }
    *rate = shown / (clock_now() - start);
    lens_play(false);
}

// The way a real camera takes: Vision itself, on a camera film without anybody in it.
static void nobody(void) {
    lens_close();
    open_take();
    wait_ready();
    Cut whole = { 0, 12, 1 };
    lay(&whole, 1, 60, 0, ^(Frame *f, uint32_t i) { f->cam_x = f->cam_y = 0.8f, f->cam_w = f->cam_h = 0.3f, f->cam_alpha = 1; });
    Style s = bare();
    lens_style(&s);
    double rate, longest, busy_rate, busy_longest;
    pace(1.5, &rate, &longest);
    s.cam_back = 2;
    lens_style(&s);
    double t0 = clock_now();
    lens_seek(2);
    free(keep_newest(1280, 800).at);
    pace(1.5, &busy_rate, &busy_longest);
    Job j;
    lens_matte(&j);
    check(j.phase == WORKING, @"playing while masks are made: %.0f pictures a second, at most %.0f ms apart (%.0f and %.0f with the room kept)", busy_rate, busy_longest * 1000, rate, longest * 1000);
    spin(60, ^bool { Job k; lens_matte(&k); return k.phase != WORKING; });
    lens_matte(&j);
    check(j.phase == DONE, @"Vision went through %d pictures in %.1f s", 11 * CAM_FPS, clock_now() - t0);
    Pixels p = still(3, 1280, 800), bare_screen;
    s.cam_back = 0;
    lens_style(&s);
    lay(&whole, 1, 60, 0, NULL);
    bare_screen = still(3, 1280, 800);
    check(psnr(p, bare_screen) > 50, @"it saw nobody, so nothing of the camera is left (%.0f dB from the screen alone)", psnr(p, bare_screen));
    free(p.at), free(bare_screen.at);
    [NSFileManager.defaultManager removeItemAtPath:in_take(@"mask.mov") error:NULL];
}

// How many pixels further left `b` shows what `a` shows, from the middle rows of the square in both.
static int slid(Pixels a, Pixels b) {
    double least = INFINITY;
    int best = 0;
    for (int d = -10; d <= 80; d++) {
        double sum = 0;
        for (int y = 100; y < 260; y += 8) for (int x = 160; x < 410; x += 2) sum += apart(px(a, x, y), px(b, x + d, y));
        if (sum < least) least = sum, best = d;
    }
    return best;
}

// The face in the camera, found by Vision in the drawn person. They sit still for two seconds, lean over
// to the left for one and a half and stay there.
static void faces(void) {
    lens_close();
    NSString *before = take_folder, *with = in_folder(@"faces");
    [NSFileManager.defaultManager createDirectoryAtPath:with withIntermediateDirectories:YES attributes:nil error:NULL];
    take_folder = with;
    enum { SECONDS = 7, LEANS = 18 * PERSON_FPS, ROWS = SECONDS * 5 };
    Pixels grey = pixels_new(640, 360);
    write_film(@"screen.mov", grey, SECONDS * 30, 30, false, 1, ^(Pixels p, int i) {});
    free(grey.at);
    write_person(LEANS, SECONDS);
    void (^open)(void) = ^{
        lens_open(bytes(with), strlen(with.UTF8String), 2, 0.25, false, false);
        wait_ready();
    };
    open();
    Job j;
    lens_faced(&j);
    check(j.phase == IDLE, @"nobody looks for a face before it is asked for");
    static Face row[ROWS + 1];
    double t0 = clock_now();
    size_t early = lens_faces(0, row, ROWS + 1);
    __block size_t some = 0;
    spin(20, ^bool {
        Job now;
        lens_faced(&now);
        size_t n = lens_faces(0, row, ROWS + 1);
        if (n && !some && now.phase == WORKING) some = n;
        return now.phase == DONE || now.phase == FAILED;
    });
    lens_faced(&j);
    size_t n = lens_faces(0, row, ROWS + 1);
    check(j.phase == DONE && n == ROWS && early == 0 && some < ROWS, @"%zu faces of %d s are there after %.2f s, the first %zu before", n, SECONDS, clock_now() - t0, some);

    // Upright the face is half a head's turn from the middle of the picture. The lean is 210 pixels.
    double worst = 0;
    int missing = 0;
    for (size_t i = 0; i < n; i++) {
        double t = i / 5.0, want = 960 - (t < 2 ? 0 : t < 3.4 ? NAN : 210);
        missing += row[i].h <= 0;
        if (!isnan(want)) worst = fmax(worst, fabs((row[i].x + row[i].w / 2) * PERSON_W - want));
    }
    check(!missing && worst < 45 && fabs(row[0].t - 0.25) < 1e-9 && fabs(row[34].t - 7.05) < 1e-9, @"it is in every picture and at most %.0f pixels of the camera off, as far as a head turns", worst);
    Face again[2];
    check(lens_faces(33, again, 2) == 2 && !memcmp(again, row + 33, sizeof again) && lens_faces(ROWS, again, 2) == 0, @"they can be read in parts");

    // The square in the middle of the canvas shows the part of the camera picture that the frame says.
    Cut whole = { 0, SECONDS, 1 };
    float mid = row[30].x + row[30].w / 2 - 0.5f;
    void (^show)(float, bool, float) = ^(float width, bool mirror, float dx) {
        Style s = bare();
        s.aspect = 16 / 9.0f;
        if (mirror) s.cam_uv = (blood_f32x4) { 1, 0, 0, 1 };
        lens_style(&s);
        lay(&whole, 1, 30, 0, ^(Frame *f, uint32_t i) { f->cam_x = f->cam_y = 0.5f, f->cam_h = 1, f->cam_w = width, f->cam_alpha = 1, f->cam_dx = dx; });
    };
    show(1, false, 0);
    Pixels all = still(6, 1280, 720);
    for (int mirror = 0; mirror < 2; mirror++) {
        show(0.5625f, mirror, mid);
        Pixels square = still(6, 1280, 720);
        double off = 0;
        for (int y = 40; y < 680; y += 8) for (int x = 320; x < 960; x += 8) off += apart(px(square, x, y), px(all, 640 + (mirror ? 640 - x - 1 : x - 640) + mid * 1280, y));
        check(off / 6400 < 3, @"the face is in the middle of a square%s (%.1f levels off on average)", mirror ? " that is mirrored" : "", off / 6400);
        if (getenv("SHOW")) pixels_save(square, [NSString stringWithFormat:@"%s/face-%d.png", getenv("SHOW"), mirror]);
        free(square.at);
    }
    show(0.5625f, false, -0.4f);
    Pixels square = still(6, 1280, 720);
    check(apart(px(square, 282, 360), px(all, 2, 360)) < 12, @"nothing outside of the camera picture shows, whatever the frame says");
    free(square.at), free(all.at);

    // New frames that look elsewhere: the preview glides there, a still is exact.
    show(0.5625f, false, mid);
    Pixels last = still(6, 640, 360);
    show(0.5625f, false, 0);
    lens_seek(6);
    free(keep_newest(640, 360).at);
    show(0.5625f, false, mid);
    __block double fastest = 0, moved = 0, first = 0, before_that = 0;
    __block int seen = 0;
    __block Pixels then = {};
    spin(1.6, ^bool {
        uint64_t b = lens_preview(640, 360);
        if (!b) return false;
        Pixels p = pixels_copy((CVPixelBufferRef)b);
        double clock = clock_now();
        // It can only tell whole pixels, so it looks now and then.
        if (!seen++ || clock - before_that > 0.05) {
            int at = slid(p, last);
            if (seen == 1) first = at; else fastest = fmax(fastest, fabs(at - moved) / (clock - before_that));
            moved = at, before_that = clock;
        }
        free(then.at);
        then = p;
        return false;
    });
    double way = -mid * 640;
    check(seen > 20 && first > 0.7 * way && first < way + 3 && fastest < 4 * way && psnr(then, last) > 45, @"when more is known the preview glides there from %.0f of %.0f pixels away, at most %.0f a second, and ends where a still is (%.0f dB)", first, way, fastest, psnr(then, last));
    free(then.at), free(last.at);

    open();
    lens_faced(&j);
    check(j.phase == DONE && lens_faces(0, row, ROWS + 1) == ROWS && j.bytes == ROWS * sizeof *row, @"it is there at once the next time, %llu bytes", j.bytes);
    lens_close();
    take_folder = before;
}

typedef struct { double l, chroma, hue; } Lab;

static Lab lab_of(RGB c) {
    double r = to_light(c.r), g = to_light(c.g), b = to_light(c.b), v[3] = {
        (0.4124 * r + 0.3576 * g + 0.1805 * b) / 0.9505, 0.2126 * r + 0.7152 * g + 0.0722 * b, (0.0193 * r + 0.1192 * g + 0.9505 * b) / 1.089,
    };
    for (int i = 0; i < 3; i++) v[i] = v[i] > 0.008856 ? cbrt(v[i]) : 7.787 * v[i] + 16 / 116.0;
    double red = 500 * (v[0] - v[1]), yellow = 200 * (v[1] - v[2]);
    return (Lab) { 116 * v[1] - 16, hypot(red, yellow), atan2(yellow, red) * 180 / M_PI };
}

static void looks(void) {
    lens_close();
    NSString *before = take_folder, *with = in_folder(@"looks");
    [NSFileManager.defaultManager createDirectoryAtPath:with withIntermediateDirectories:YES attributes:nil error:NULL];
    take_folder = with;
    // Skin from the light and the dark patch of a ColorChecker to what a bright lamp makes of it, then greys.
    enum { SKINS = 5, ALL = 16, W = 1280, H = 720 };
    static const uint32_t shades[ALL] = { 0xC29682, 0x735244, 0xECB492, 0xDB9670, 0xF1CDB9, 0x000000, 0x101010, 0x202020, 0x404040, 0x606060, 0x808080, 0xA0A0A0, 0xC0C0C0, 0xE0E0E0, 0xF4F4F4, 0xFFFFFF };
    Pixels sheet = pixels_new(W, H), grey = pixels_new(640, 360);
    CGContextRef c = painter(sheet);
    for (int i = 0; i < ALL; i++) fill(c, shades[i], CGRectMake(i % 4 * W / 4, i / 4 * H / 4, W / 4, H / 4));
    CGContextRelease(c);
    write_film(@"camera.mov", sheet, 60, 30, false, 8, ^(Pixels p, int i) {});
    write_film(@"screen.mov", grey, 60, 30, false, 1, ^(Pixels p, int i) {});
    free(sheet.at), free(grey.at);
    lens_open(bytes(with), strlen(with.UTF8String), 2, 0, false, false);
    wait_ready();
    Cut whole = { 0, 2, 1 };
    lay(&whole, 1, 30, 0, ^(Frame *f, uint32_t i) { f->cam_x = f->cam_y = 0.5f, f->cam_w = f->cam_h = 1, f->cam_alpha = 1; });
    Style (^toned)(blood_f32x4, float) = ^(blood_f32x4 tone, float color) {
        Style s = bare();
        s.aspect = 16 / 9.0f, s.cam_tone = tone, s.cam_color = color;
        lens_style(&s);
        return s;
    };
    RGB (^shade)(Pixels, int) = ^(Pixels p, int i) { return px(p, (i % 4 + 0.5) * W / 4, (i / 4 + 0.5) * H / 4); };

    toned((blood_f32x4) {}, 0);
    Pixels plain_ = still(1, W, H);
    int off = 0;
    for (int i = 0; i < ALL; i++) off = MAX(off, apart(shade(plain_, i), (RGB) { shades[i] >> 16, shades[i] >> 8 & 255, shades[i] & 255 }));
    check(off <= 2, @"without a look the camera is as recorded (off by %d)", off);

    // The looks as `reel.grades` has them.
    NSString *source = [NSString stringWithContentsOfFile:@"reel/tone.blood" encoding:NSUTF8StringEncoding error:NULL];
    NSRegularExpression *entry = [NSRegularExpression regularExpressionWithPattern:@"name: \"(\\w+)\", tone: reel.Tone \\{(.*?)\\}" options:0 error:NULL];
    NSArray<NSTextCheckingResult *> *named = [entry matchesInString:source options:0 range:NSMakeRange(0, source.length)];
    check(named.count == 8, @"there are %zu looks", named.count);
    float (^number)(NSString *, NSString *) = ^(NSString *all, NSString *field) {
        NSRange at = [all rangeOfString:[field stringByAppendingString:@": "]];
        return at.length ? [all substringFromIndex:NSMaxRange(at)].floatValue : 0;
    };
    for (NSTextCheckingResult *m in named) {
        NSString *name = [source substringWithRange:[m rangeAtIndex:1]], *tone = [source substringWithRange:[m rangeAtIndex:2]];
        float color = number(tone, @"color");
        toned((blood_f32x4) { number(tone, @"light"), number(tone, @"warmth"), number(tone, @"tint"), number(tone, @"punch") }, color);
        Pixels p = still(1, W, H);
        double left = 0, right = 0, rich = 0, pale = 9, step = 99;
        int most = 0;
        for (int i = 0; i < SKINS; i++) {
            RGB skin = shade(p, i);
            Lab was = lab_of(shade(plain_, i)), is = lab_of(skin);
            left = fmin(left, is.hue - was.hue), right = fmax(right, is.hue - was.hue);
            rich = fmax(rich, is.chroma / was.chroma), pale = fmin(pale, is.chroma / was.chroma), most = MAX(most, skin.r);
        }
        for (int i = SKINS + 1; i < ALL; i++) step = fmin(step, lab_of(shade(p, i)).l - lab_of(shade(p, i - 1)).l);
        RGB white = shade(p, ALL - 1), black = shade(p, SKINS);
        // Towards yellow, and stronger, is the way to an orange face.
        if (color > -1) check(right < 3 && left > -12 && rich < 1.35 && pale > 0.55 && most < 255, @"%@: skin turns %.1f to %.1f degrees and is %.2f to %.2f times as colourful, red goes to %d", name, left, right, pale, rich, most);
        check(step > 0.8 && apart(white, (RGB) { 255, 255, 255 }) <= 2 && apart(black, (RGB) {}) <= 1, @"%@: every step of grey is kept, the smallest is %.1f", name, step);
        free(p.at);
    }

    int folded = 0;
    for (int k = 0; k < 32; k++) {
        toned((blood_f32x4) { k & 1 ? 1 : -1, k & 2 ? 1 : -1, k & 4 ? 1 : -1, k & 8 ? 1 : -1 }, k & 16 ? 1 : -1);
        Pixels p = still(1, W, H);
        for (int i = SKINS + 1; i < ALL; i++) folded += lab_of(shade(p, i)).l < lab_of(shade(p, i - 1)).l - 0.1;
        folded += apart(shade(p, ALL - 1), (RGB) { 255, 255, 255 }) > 3;
        free(p.at);
    }
    check(!folded, @"even with every control at an end light stays in order and white is white (%d)", folded);

    toned((blood_f32x4) { 0.15f, 0, 0, 0.4f }, -1);
    Pixels mono = still(1, W, H);
    int tinted = 0;
    for (int i = 0; i < ALL; i++) { RGB s = shade(mono, i); tinted = MAX(tinted, MAX(s.r, MAX(s.g, s.b)) - MIN(s.r, MIN(s.g, s.b))); }
    check(tinted <= 1, @"without colour everything is grey (%d)", tinted);

    toned((blood_f32x4) { 0.4f, 0.35f, 0.2f, 0.55f }, 0.2f);
    Pixels shown = still(1, W, H);
    Job j;
    export_to(in_folder(@"looks.mp4"), (Export) { .w = W, .h = H, .fps = 30, .codec = HEVC, .quality = 0.8 }, &j);
    __block int differs = 0, i = 0;
    read_film(in_folder(@"looks.mp4"), ^(CVPixelBufferRef b, double t) {
        if (i++ != 30) return;
        Pixels p = pixels_copy(b);
        for (int k = 0; k < ALL; k++) differs = MAX(differs, apart(shade(p, k), shade(shown, k)));
        free(p.at);
    });
    check(j.phase == DONE && i == 60 && differs <= 3, @"an export has the colours of the preview (off by %d)", differs);
    free(plain_.at), free(mono.at), free(shown.at);
    lens_close();
    take_folder = before;
}

static void share_sheet(void) {
    [NSApplication sharedApplication];
    [NSApp finishLaunching];
    NSWindow *shown = [[NSWindow alloc] initWithContentRect:NSMakeRect(300, 300, 500, 300) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    [shown orderFrontRegardless];
    NSRect inside = [shown contentRectForFrameRect:shown.frame];
    NSPoint at = NSEvent.mouseLocation;
    if (!NSPointInRect(at, inside)) at = (NSPoint){ NSMidX(inside), NSMidY(inside) };
    NSString *file = in_folder(@"screen.mov");
    CFTimeInterval asked = CACurrentMediaTime();
    lens_share(bytes(file), strlen(file.UTF8String));
    double back = CACurrentMediaTime() - asked;
    __block NSWindow *sheet = nil;
    bool open = spin(5, ^bool {
        for (NSWindow *w in NSApp.windows) if (w != shown && w.visible) sheet = w;
        return sheet != nil;
    });
    NSRect f = sheet.frame;
    check(open && fabs(NSMidX(f) - at.x) < 2 && fabs(NSMaxY(f) - at.y) < 40, @"the share sheet hangs from the pointer (%.0f, %.0f from it, the call took %.0f ms)", NSMidX(f) - at.x, NSMaxY(f) - at.y, back * 1e3);
    [shown close];
}

// Reading the text on the screen while the video plays, and what can go wrong with it.
static void search_beside(void) {
    double rate, longest, busy_rate, busy_longest;
    pace(1.5, &rate, &longest);
    lens_search(bytes(take_folder), strlen(take_folder.UTF8String));
    pace(1.5, &busy_rate, &busy_longest);
    Found f;
    lens_searched(&f);
    check(f.phase != FAILED && f.progress > 0.3 && busy_rate > rate - 3 && busy_longest < 0.05, @"playing while %.0f%% of the film is searched: %.0f pictures a second, at most %.0f ms apart (%.0f and %.0f without)",
          f.progress * 100, busy_rate, busy_longest * 1000, rate, longest * 1000);
    lens_search_stop();
    lens_searched(&f);
    check(f.phase == IDLE, @"a search can be stopped");
    NSString *nothing = in_folder(@"nothing.vial");
    lens_search(bytes(nothing), strlen(nothing.UTF8String));
    __block Found g;
    bool over = spin(5, ^bool { lens_searched(&g); return g.phase != WORKING; });
    check(over && g.phase == FAILED && [last_error() hasPrefix:@"“nothing.vial” could not be searched."], @"a recording that is not there fails with: %@", last_error());
    lens_search_stop();
}

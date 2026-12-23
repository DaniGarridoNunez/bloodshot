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
    take_folder = before;
}

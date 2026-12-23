// The part of compose_test.m for what somebody says over the video. The microphone is the one that beeps at each
// whole second of the host clock, so it is known to which picture every beep belongs.

enum { CAPTURING = 2 }; // `ROLLING` of the other half.
void set_fakes(NSString *words);

static bool said_so(uint32_t phase) { Spoken s; lens_spoken(&s); return s.phase == phase; }
static void lay_over(Over o) { lens_overs(&o, 1); }

// Speaks from output second `at` to `end` or until `seconds` have passed, and returns the host second at which
// output second 0 would have been seen.
static double speak_over(uint32_t n, double at, double end, double seconds, Spoken *out) {
    lens_mic_open(bytes(@"fake:mic"), 8);
    spin(5, ^bool { return lens_state(2) == 2; });
    lens_seek(at);
    // So that the beeps lie a quarter of a second after those of the Mac's sound.
    while (fabs(fmod(clock_now() - at + 100, 1) - 0.75) > 0.004) spin(0.001, NULL);
    lens_speak(n, at, end);
    double before = clock_now();
    __block double begun = NAN;
    spin(seconds, ^bool {
        Play p;
        double clock = clock_now();
        lens_player(&p);
        if (p.playing) begun = clock - p.at;
        lens_preview(320, 200);
        return !p.playing;
    });
    double played = clock_now() - before;
    if (played < end - at) lens_hush();
    spin(3, ^bool { return said_so(DONE) || said_so(FAILED); });
    lens_spoken(out);
    lens_mic_close();
    check(out->phase == DONE && fabs(out->seconds - fmin(played, end - at)) < 0.02, @"%.3f s of speaking make %.3f s of sound", played, out->seconds);
    return begun;
}

// Where it gets loud after 200 ms of near silence.
static NSArray<NSNumber *> *onsets(NSString *path, float loud) {
    NSData *all = sound_of(path);
    const float *v = all.bytes;
    NSMutableArray *found = [NSMutableArray array];
    size_t last = 0;
    for (size_t i = 0; i < all.length / sizeof *v; i++) {
        if (fabsf(v[i]) < loud) continue;
        if (!found.count || i - last > 9600) [found addObject:@(i / 48000.0)];
        last = i;
    }
    return found;
}

// How far beeps are from the whole host seconds they were made at. `begun` is the host second of the file's start.
static double astray(NSArray<NSNumber *> *beeps, double begun) {
    double worst = 0;
    for (NSNumber *b in beeps) worst = fmax(worst, fabs(remainder(b.doubleValue + begun, 1)));
    return worst;
}

static NSString *said_as(uint32_t n) { return in_take([NSString stringWithFormat:@"over-%u.m4a", n]); }

static Export exact(void) {
    Export e = little;
    e.codec = PRORES;
    return e;
}

static void spoken_over(void) {
    Style s = bare();
    lens_style(&s);
    Cut whole = { 0, 12, 1 };
    lay(&whole, 1, 30, 0, NULL);
    lens_cut(&whole, 1, 1, 1);
    Job j;
    export_to(in_folder(@"before.mov"), exact(), &j);

    Spoken said;
    double begun = speak_over(1, 2, 6.5, 9, &said);
    Play p;
    lens_player(&p);
    check(!p.playing && fabs(p.at - 6.5) < 1e-9 && fabs(said.seconds - 4.5) < 1e-3, @"it ends by itself where it has to, at %.3f", p.at);
    check(!caught || caught.rate == 0, @"and the video is not heard meanwhile");
    NSArray *beeps = onsets(said_as(1), 0.05);
    check(beeps.count == 5 && astray(beeps, begun + 2) < 0.004, @"its %zu beeps are at most %.1f ms from the pictures they were heard at", (size_t)beeps.count, 1000 * astray(beeps, begun + 2));
    float wave[400];
    size_t n = lens_over_wave(1, wave, 400);
    check(n >= 225 && n <= 226 && wave[16] > 0.6 && wave[30] < 0.1, @"its wave has %zu numbers, %.2f in a beep and %.2f after it", n, wave[16], wave[30]);

    // In step in the finished video: with something cut out and sped up before it, and with its first second gone.
    Cut cuts[] = { { 0, 1, 2 }, { 1.5, 12, 1 } };
    lay(cuts, 2, 30, 0, NULL);
    lens_cut(cuts, 2, 0, 0);
    lay_over((Over) { .at = 2, .from = 1, .length = 3.5, .level = 1, .n = 1 });
    export_to(in_folder(@"over.mov"), exact(), &j);
    beeps = onsets(in_folder(@"over.mov"), 0.02);
    double off = astray(beeps, begun + 1); // Output second 2 shows what was seen at 3.
    check(j.phase == DONE && beeps.count == 4 && off < 0.004, @"in an exported video with cuts before it, %zu beeps are at most %.1f ms off", (size_t)beeps.count, 1000 * off);

    // Under it the microphone is silent and the Mac's sound goes down.
    lay(&whole, 1, 30, 0, NULL);
    lens_cut(&whole, 1, 1, 1);
    lay_over((Over) { .at = 2, .from = 0, .length = 4.5, .level = 1, .n = 1 });
    export_to(in_folder(@"under.mov"), exact(), &j);
    size_t m;
    double *mac = tone_in(in_folder(@"under.mov"), 1000, &m), *mic = tone_in(in_folder(@"under.mov"), 440, &m), *was = tone_in(in_folder(@"before.mov"), 1000, &m), *mic_was = tone_in(in_folder(@"before.mov"), 440, &m);
    // The middle of the beep that begins at second `t`.
    double (^change)(double *, double *, double) = ^(double *now, double *then, double t) { return now[(int)round(100 * t) + 3] - then[(int)round(100 * t) + 3]; };
    check(fabs(change(mac, was, 4) + 20) < 1 && fabs(change(mac, was, 1)) < 0.2 && fabs(change(mac, was, 9)) < 0.2, @"the Mac's sound is %.1f dB louder under it, %.1f before and %.1f after it", change(mac, was, 4), change(mac, was, 1), change(mac, was, 9));
    check(mic[353] < -60 && mic[553] < -60 && fabs(change(mic, mic_was, 1.5)) < 0.2 && fabs(change(mic, mic_was, 7.5)) < 0.2, @"the microphone is at %.0f dB under it, and %.1f dB louder after it", fmax(mic[353], mic[553]), change(mic, mic_was, 7.5));
    free(mac), free(mic), free(was), free(mic_was);

    // The edit may say more than there is, because of a crash. What the voice took the place of does not come back.
    lay_over((Over) { .at = 2, .from = 0, .length = 6.5, .level = 1, .n = 1 });
    export_to(in_folder(@"short.mov"), exact(), &j);
    mic = tone_in(in_folder(@"short.mov"), 440, &m), mic_was = tone_in(in_folder(@"before.mov"), 440, &m);
    check(mic[753] < -60 && mic_was[753] > -30 && fabs(change(mic, mic_was, 9.5)) < 0.2, @"where a voice of 6.5 s has only 4.5 the microphone is at %.0f dB, not at %.0f", mic[753], mic_was[753]);
    free(mic);
    lay_over((Over) { .at = 2, .from = 4.6, .length = 1.8, .level = 1, .n = 1 });
    export_to(in_folder(@"none.mov"), exact(), &j);
    mic = tone_in(in_folder(@"none.mov"), 440, &m);
    check(j.phase == DONE && mic[353] < -60, @"and where it has nothing at %.0f dB", mic[353]);
    free(mic), free(mic_was);

    lens_overs(NULL, 0);
    export_to(in_folder(@"after.mov"), exact(), &j);
    // Two exports of one thing differ in some samples too: of 13, eleven by 0.00063. The decoder of the Mac does that.
    NSData *then = sound_of(in_folder(@"before.mov")), *now = sound_of(in_folder(@"after.mov"));
    float off_by = then.length == now.length ? 0 : 1;
    for (size_t i = 0; i < then.length / 4 && off_by < 1; i++) off_by = fmaxf(off_by, fabsf(((const float *)then.bytes)[i] - ((const float *)now.bytes)[i]));
    check(off_by < 0.001f, @"without it all is as it was, %.5f apart at most", off_by);
}

// Whatever happens to its file, nobody is told that a voice is there when it is not.
static void over_troubled(void) {
    Cut whole = { 0, 12, 1 };
    lay(&whole, 1, 30, 0, NULL);
    lens_cut(&whole, 1, 1, 1);
    Spoken said;
    NSData *other = [@"somebody's voice" dataUsingEncoding:NSUTF8StringEncoding];
    [other writeToFile:said_as(20) atomically:NO];
    lens_speak(20, 2, 6);
    spin(3, ^bool { return said_so(FAILED); });
    lens_spoken(&said);
    check(said.phase == FAILED && said.seconds == 0 && [[NSData dataWithContentsOfFile:said_as(20)] isEqual:other], @"a voice is never written over: “%@”", last_error());

    lens_mic_open(bytes(@"fake:mic"), 8);
    spin(5, ^bool { return lens_state(2) == 2; });
    lens_speak(21, 2, 6);
    spin(1.5, NULL);
    [NSFileManager.defaultManager removeItemAtPath:said_as(21) error:NULL];
    lens_hush();
    spin(3, ^bool { return said_so(DONE) || said_so(FAILED); });
    lens_spoken(&said);
    check(said.phase == FAILED && said.seconds == 0, @"one that cannot be read when it is over has %.1f s: “%@”", said.seconds, last_error());
    lens_mic_close();

    set_fakes(@"1 busy=2-4");
    double begun = speak_over(22, 2, 7, 9, &said);
    NSArray *beeps = onsets(said_as(22), 0.05);
    check(beeps.count == 5 && astray(beeps, begun + 2) < 0.004, @"after two seconds in which the disk took nothing all %zu beeps are there, at most %.1f ms off", (size_t)beeps.count, 1000 * astray(beeps, begun + 2));

    set_fakes(@"1 busy=1-99");
    lens_mic_open(bytes(@"fake:mic"), 8);
    spin(5, ^bool { return lens_state(2) == 2; });
    lens_speak(23, 0, 12);
    double from = clock_now();
    spin(14, ^bool { return said_so(FAILED); });
    double took = clock_now() - from;
    lens_spoken(&said);
    double there = sound_of(said_as(23)).length / 4 / 48000.0;
    check(said.phase == FAILED && took < 11.6 && there > 0.5 && fabs(said.seconds - there) < 0.1, @"a disk that takes nothing any more is given up after %.1f s, and the %.1f s it has are told as %.1f: “%@”", took, there, said.seconds, last_error());
    lens_mic_close();

    set_fakes(@"1 mute");
    speak_over(24, 2, 7, 1.5, &said);
    float wave[100], top = 0;
    size_t n = lens_over_wave(24, wave, 100);
    for (size_t i = 0; i < n; i++) top = fmaxf(top, wave[i]);
    check(n >= 74 && top == 0, @"what a microphone gives that is switched off is %.0f for all its %zu numbers", top, n);
    set_fakes(@"1");
}

// Real words over a song: spoken loudly, softly, and softly with sharp consonants.
static void words_over(void) {
    AVAudioFile *from = [[AVAudioFile alloc] initForReading:[NSURL fileURLWithPath:@"build/speech.wav"] error:NULL];
    AVAudioPCMBuffer *b = [[AVAudioPCMBuffer alloc] initWithPCMFormat:from.processingFormat frameCapacity:(uint32_t)from.length];
    [from readIntoBuffer:b error:NULL];
    double long_ = from.length / 48000.0;
    for (int k = 0; k < 3; k++) {
        float *v = b.floatChannelData[0], by = k == 1 ? 0.05f : 1;
        for (uint32_t i = 0; i < b.frameLength; i++) v[i] *= by;
        // A millisecond each, four a second.
        if (k == 2) for (uint32_t i = 0; i < b.frameLength; i++) if (i % 12000 < 48) v[i] += 0.3f * sinf(i % 12000 * 0.4f);
        [[[AVAudioFile alloc] initForWriting:[NSURL fileURLWithPath:said_as(2 + k)] settings:@{ AVFormatIDKey: @(kAudioFormatMPEG4AAC), AVSampleRateKey: @48000, AVNumberOfChannelsKey: @1 } error:NULL] writeFromBuffer:b error:NULL];
    }
    Cut whole = { 0, 12, 1 };
    lay(&whole, 1, 30, 0, NULL);
    Job j;
    double loud[3], peak[3];
    for (int k = 0; k < 3; k++) {
        lay_over((Over) { .at = 0, .length = long_, .level = 1, .n = 2 + k });
        NSString *path = in_folder(@[ @"loud.mov", @"soft.mov", @"sharp.mov" ][k]);
        export_to(path, exact(), &j);
        judge(path, &loud[k], &peak[k]);
    }
    check(fabs(loud[0] + 16) < 1.5 && fabs(loud[1] + 16) < 1.5 && peak[1] < 0, @"spoken loudly or 26 dB more softly, it is at %.1f and %.1f LUFS, with peaks at %.1f dB", loud[0], loud[1], peak[1]);
    check(peak[2] < 0 && peak[2] > -3, @"with sharp consonants its peaks are at %.1f dB, and it is at %.1f LUFS", peak[2], loud[2]);

    enum { HZ = 5000 };
    lay_music(write_song(@"bed.wav", 20, ^(double t) { return hum(t, HZ, 0.3); }), 1);
    lay_over((Over) { .at = 1, .length = long_, .level = 1, .n = 2 });
    export_to(in_folder(@"bed.mov"), exact(), &j);
    size_t n;
    double *a = tone_in(in_folder(@"bed.mov"), HZ, &n), under = middle(a, 3, 6);
    // The words of speech.wav pause from 7.2 to 9.7.
    double pause = -INFINITY;
    for (int i = 750; i < 1050; i++) pause = fmax(pause, a[i]);
    check(fabs(pause - under - 12) < 1.5, @"a song goes down for it, to %.1f dB, and comes back to %.1f dB in its pause", under, pause);
    free(a);
    lay_music(@"", 1);

    // The preview plays the same.
    lens_seek(1);
    lens_play(true);
    spin(3, ^bool { Play q; lens_player(&q); lens_preview(320, 200); return q.at > 1.3; });
    bool there = false;
    for (AVCompositionTrack *t in ((AVComposition *)caught.currentItem.asset).tracks) if (t.segments.count) there |= [t.segments.lastObject.sourceURL.lastPathComponent isEqual:@"over-2.m4a"];
    lens_play(false);
    check(there, @"it is heard in the preview");

    lay_over((Over) { .at = 1, .length = 2, .level = 1, .n = 9 });
    export_to(in_folder(@"never.mov"), exact(), &j);
    check(j.phase == FAILED && ![NSFileManager.defaultManager fileExistsAtPath:in_folder(@"never.mov")], @"one whose file is gone stops an export: “%@”", last_error());
    lens_overs(NULL, 0);
}

// What `over_killed` runs until it kills it.
static void speak_until_killed(void) {
    open_take();
    wait_ready();
    Cut whole = { 0, 12, 1 };
    lay(&whole, 1, 30, 0, NULL);
    lens_mic_open(bytes(@"fake:mic"), 8);
    spin(5, ^bool { return lens_state(2) == 2; });
    lens_speak(7, 0, 12);
    spin(12, NULL);
}

static void over_killed(void) {
    NSTask *t = [NSTask launchedTaskWithExecutableURL:[NSURL fileURLWithPath:NSProcessInfo.processInfo.arguments[0]] arguments:@[ @"speaking", take_folder ] error:NULL terminationHandler:nil];
    // It is there from the moment that speaking begins.
    spin(10, ^bool { return [NSFileManager.defaultManager fileExistsAtPath:said_as(7)]; });
    double from = clock_now();
    spin(4.6, NULL);
    kill(t.processIdentifier, SIGKILL);
    double spoke = clock_now() - from;
    [t waitUntilExit];
    [NSFileManager.defaultManager removeItemAtPath:[NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"bloodshot-compose-%d", t.processIdentifier]] error:NULL];
    double left = sound_of(said_as(7)).length / 4 / 48000.0;
    check(spoke - left < 1.5 && left <= spoke, @"killed after %.1f s, %.1f s of it are still there", spoke, left);
    Cut whole = { 0, 12, 1 };
    lay(&whole, 1, 30, 0, NULL);
    // The edit may say more than there is.
    lay_over((Over) { .at = 1, .length = spoke, .level = 1, .n = 7 });
    Job j;
    export_to(in_folder(@"left.mov"), exact(), &j);
    check(j.phase == DONE && onsets(in_folder(@"left.mov"), 0.02).count >= 3, @"and can be exported");
    lens_overs(NULL, 0);
}

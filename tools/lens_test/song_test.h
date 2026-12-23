// The part of compose_test.m for the music under a video. Songs are made here, of tones that no voice has.

// A song at 48 kHz in stereo whose left half is `at(seconds)`.
static NSString *write_song(NSString *name, double seconds, float (^at)(double)) {
    NSString *path = in_folder(name);
    NSDictionary *pcm = @{ AVFormatIDKey: @(kAudioFormatLinearPCM), AVSampleRateKey: @48000, AVNumberOfChannelsKey: @2, AVLinearPCMBitDepthKey: @24, AVLinearPCMIsFloatKey: @NO, AVLinearPCMIsBigEndianKey: @NO, AVLinearPCMIsNonInterleaved: @NO };
    AVAudioFile *file = [[AVAudioFile alloc] initForWriting:[NSURL fileURLWithPath:path] settings:pcm error:NULL];
    AVAudioPCMBuffer *b = [[AVAudioPCMBuffer alloc] initWithPCMFormat:file.processingFormat frameCapacity:seconds * 48000];
    b.frameLength = b.frameCapacity;
    for (uint32_t i = 0; i < b.frameLength; i++) b.floatChannelData[0][i] = b.floatChannelData[1][i] = at(i / 48000.0);
    [file writeFromBuffer:b error:NULL];
    return path;
}

static float hum(double t, double hz, double level) { return level * sin(2 * M_PI * hz * t); }

static void lay_music(NSString *path, float level) { lens_music(bytes(path), strlen(path.UTF8String), level); }

// Decibels of the tone at `hz` around each hundredth of a second.
static double *tone_in(NSString *path, double hz, size_t *n) {
    enum { WINDOW = 2400 };
    NSData *all = sound_of(path);
    const float *v = all.bytes;
    size_t count = all.length / sizeof *v;
    double *out = calloc(*n = count / 480, sizeof *out);
    for (size_t i = 0; i < *n; i++) {
        double re = 0, im = 0, weight = 0;
        for (int k = 0; k < WINDOW; k++) {
            long at = (long)i * 480 + k - WINDOW / 2;
            if (at < 0 || at >= (long)count) continue;
            double w = 0.5 - 0.5 * cos(2 * M_PI * k / WINDOW);
            re += w * v[at] * cos(2 * M_PI * hz * at / 48000), im += w * v[at] * sin(2 * M_PI * hz * at / 48000), weight += w;
        }
        out[i] = 20 * log10(2 * hypot(re, im) / weight + 1e-6);
    }
    return out;
}

static double middle(const double *v, double from, double to) {
    double sum = 0;
    for (int i = from * 100; i < (int)(to * 100); i++) sum += v[i];
    return sum / ((to - from) * 100);
}

static const Export little = { .w = 320, .h = 200, .fps = 30, .codec = HEVC, .quality = 0.5 };

static void under_a_voice(void) {
    NSString *before = take_folder, *with = in_folder(@"sung");
    [NSFileManager.defaultManager createDirectoryAtPath:with withIntermediateDirectories:YES attributes:nil error:NULL];
    take_folder = with;
    write_spoken();
    lens_open(bytes(with), strlen(with.UTF8String), 2, 0, true, true);
    wait_ready();
    Style s = bare();
    lens_style(&s);
    lens_clean(true);
    Cut whole = { 0, 12, 1 };
    lay(&whole, 1, 30, 0, NULL);
    lens_cut(&whole, 1, 0, 1);

    enum { HZ = 5000 };
    NSString *loud = write_song(@"loud.wav", 20, ^(double t) { return hum(t, HZ, 0.95); }), *quiet = write_song(@"quiet.wav", 20, ^(double t) { return hum(t, HZ, 0.02); });
    NSString *there = in_take(@"music-1.wav");
    Job j;
    lens_bring(bytes(loud), strlen(loud.UTF8String), bytes(there), strlen(there.UTF8String));
    spin(10, ^bool { Job k; lens_brought(&k); return k.phase != WORKING; });
    lens_brought(&j);
    check(j.phase == DONE && [NSFileManager.defaultManager contentsEqualAtPath:loud andPath:there], @"a song is copied into the recording");
    export_to(in_folder(@"alone.mp4"), little, &j);
    lay_music(there, 1);
    double t0 = clock_now();
    export_to(in_folder(@"loud.mp4"), little, &j);
    double took = clock_now() - t0;
    lay_music(quiet, 1);
    export_to(in_folder(@"quiet.mp4"), little, &j);
    check(j.phase == DONE, @"a video with music is exported (%.2f s)", took);

    size_t n;
    double *a = tone_in(in_folder(@"loud.mp4"), HZ, &n), *b = tone_in(in_folder(@"quiet.mp4"), HZ, &n);
    double under = middle(a, 2, 5), pause = middle(a, 7.5, 8), voice = decibels(sound_of(in_folder(@"alone.mp4")), 2, 5);
    check(fabs(pause - under - 12) < 1 && voice - under > 14, @"the song is at %.1f dB in the pause and at %.1f dB under words of %.1f dB", pause, under, voice);
    check(fabs(under - middle(b, 2, 5)) < 0.5 && fabs(pause - middle(b, 7.5, 8)) < 0.5, @"one mastered 34 dB quieter is %.1f and %.1f dB apart from it there", under - middle(b, 2, 5), pause - middle(b, 7.5, 8));
    double steepest = 0;
    // Where no word has anything of that tone.
    for (int i = 620; i < 850; i++) steepest = fmax(steepest, fabs(a[i + 1] - a[i]));
    check(steepest < 1, @"it glides there, no more than %.2f dB in a hundredth of a second", steepest);
    free(a), free(b);

    // The end of a sentence at half speed, then the beginning. Before that, the same pause cut out.
    Cut joined[] = { { 0, 6, 1 }, { 8.7, 12, 1 } }, slowed[] = { { 5.5, 9, 0.5 }, { 0, 4, 1 } };
    lens_cut(joined, 2, 0, 1);
    export_to(in_folder(@"joined.mp4"), little, &j);
    a = tone_in(in_folder(@"joined.mp4"), HZ, &n);
    double top = -INFINITY;
    for (int i = 100; i < 700; i++) top = fmax(top, a[i]);
    check(top < under + 2, @"without the pause it stays down, at %.1f dB at most", top);
    free(a);
    lay(slowed, 2, 30, 0, NULL);
    lens_cut(slowed, 2, 0, 1);
    export_to(in_folder(@"slowed.mp4"), little, &j);
    a = tone_in(in_folder(@"slowed.mp4"), HZ, &n);
    double longer = middle(a, 3, 5.4), after = middle(a, 7.2, 8.4);
    check(fabs(longer - pause) < 1 && fabs(after - under) < 1, @"at half speed it is up for all of the longer pause, at %.1f dB, and down for the words after the cut, at %.1f dB", longer, after);
    free(a);

    // The player plays the same, and what only gets louder does not interrupt it.
    lay(&whole, 1, 30, 0, NULL);
    lens_cut(&whole, 1, 0, 1);
    lay_music(there, 1);
    bool (^at)(double) = ^(double t) { return spin(3, ^bool { Play q; lens_player(&q); lens_preview(320, 200); return q.at > t; }); };
    NSArray<NSString *> *(^files)(void) = ^{
        NSMutableArray *names = [NSMutableArray array];
        for (AVCompositionTrack *t in ((AVComposition *)caught.currentItem.asset).tracks) if (t.segments.count) [names addObject:t.segments.firstObject.sourceURL.lastPathComponent];
        return names;
    };
    lens_seek(1);
    lens_play(true);
    at(1.2);
    AVPlayerItem *item = caught.currentItem;
    AVAudioMix *mix = item.audioMix;
    lay_music(there, 0.5);
    at(1.4);
    check([files() containsObject:@"music-1.wav"] && caught.currentItem == item && item.audioMix != mix, @"it is there in the preview, and gets softer while it plays (%@)", [files() componentsJoinedByString:@", "]);
    lay_music(@"", 1);
    at(1.6);
    Play p;
    lens_player(&p);
    check(![files() containsObject:@"music-1.wav"] && p.playing, @"and is gone without a stop once it is taken away");
    lens_play(false);
    take_folder = before;
}

static void over_and_over(void) {
    Style s = bare();
    lens_style(&s);
    Cut whole = { 0, 12, 1 };
    lay(&whole, 1, 30, 0, NULL);
    // Three seconds with silence at both ends, so it begins again every 2.86. The first tone meets itself in the
    // same phase each time and must not have a hole. The second does not, and clicks where it is only cut.
    NSString *path = write_song(@"short.wav", 3.3, ^(double t) { return t < 0.2 || t >= 3.1 ? 0 : hum(t, 1000, 0.4) + hum(t, 1234.5, 0.1); });
    lay_music(path, 1);
    Export prores = little;
    prores.codec = PRORES;
    Job j;
    export_to(in_folder(@"loop.mov"), prores, &j);
    size_t n;
    double *a = tone_in(in_folder(@"loop.mov"), 1000, &n), low = INFINITY, high = -INFINITY;
    for (int i = 100; i < 940; i++) low = fmin(low, a[i]), high = fmax(high, a[i]);
    check(j.phase == DONE && high - low < 1, @"it begins again and again without a hole, %.1f to %.1f dB", low, high);
    const float *v = sound_of(in_folder(@"loop.mov")).bytes;
    double bend[2] = {};
    for (size_t i = 48000; i < 9.4 * 48000; i++) {
        double into = fmod(i / 48000.0, 2.86);
        bool joint = i > 2 * 48000 && (into < 0.06 || into > 2.84);
        bend[joint] = fmax(bend[joint], fabs(v[i + 1] - 2 * v[i] + v[i - 1]));
    }
    check(bend[1] < 1.3 * bend[0], @"and without a click, its curve is %.2f times as sharp there as elsewhere", bend[1] / bend[0]);
    double soft = a[5], full = middle(a, 2, 4), half = a[1075], last = a[1194];
    check(full - soft > 15 && half < full - 4 && half > full - 9 && last < full - 25, @"it starts at %.0f dB, is at %.0f dB, and fades over %.0f to %.0f dB", soft, full, half, last);
    free(a);

    // Loudness where nobody speaks, as somebody else measures it.
    NSString *hiss = write_song(@"hiss.wav", 20, ^(double t) { return (float)(0.05 * (drand48() - 0.5)); });
    lay_music(hiss, 1);
    export_to(in_folder(@"hiss.mp4"), little, &j);
    double loudness = 0, peak = 0;
    judge(in_folder(@"hiss.mp4"), &loudness, &peak);
    check(fabs(loudness + 16) < 1.5, @"where nobody speaks it is as loud as a voice, %.1f LUFS", loudness);
    lay_music(@"", 1);
}

static void no_song(void) {
    NSFileManager *files = NSFileManager.defaultManager;
    NSString *wrong = in_folder(@"notes.mp3"), *to = in_folder(@"music-7.mp3"), *still = write_song(@"still.wav", 2, ^(double t) { return 0.0f; });
    [@"no music" writeToFile:wrong atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    for (NSString *from in @[ wrong, still, in_folder(@"never.mp3") ]) {
        lens_bring(bytes(from), strlen(from.UTF8String), bytes(to), strlen(to.UTF8String));
        spin(5, ^bool { Job k; lens_brought(&k); return k.phase != WORKING; });
        Job j;
        lens_brought(&j);
        check(j.phase == FAILED && ![files fileExistsAtPath:to], @"%@ is not taken: “%@”", from.lastPathComponent, last_error());
    }
    Cut some = { 0, 2, 1 };
    lay(&some, 1, 30, 0, NULL);
    lay_music(in_folder(@"gone.mp3"), 1);
    spin(5, ^bool { Job k; lens_song(&k); return k.phase != WORKING; });
    Job song, film, moving;
    lens_song(&song);
    export_to(in_folder(@"gone.mp4"), little, &film);
    NSString *why = last_error();
    check(song.phase == FAILED && film.phase == FAILED && ![files fileExistsAtPath:in_folder(@"gone.mp4")], @"a song that is gone stops an export: “%@”", why);
    Export picture = little;
    picture.codec = GIF;
    export_to(in_folder(@"gone.gif"), picture, &moving);
    check(moving.phase == DONE, @"but not one that has no sound");
    lay_music(@"", 1);
    lens_song(&song);
    export_to(in_folder(@"back.mp4"), little, &film);
    check(song.phase == IDLE && film.phase == DONE, @"and it exports again once the song is taken away");
}

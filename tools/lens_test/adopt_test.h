// The part of compose_test.m for movies that become recordings. `scripts/movies.sh` makes them. Every picture of them
// has its own time in it, as tools/stage writes it.

typedef struct {
    const char *file;
    int w, h;
    double fps;                // 0 when it is not steady.
    bool copied, sound;
    double first_beep;         // Seconds. The next ones follow a second apart, and the movie is as much longer.
    int off;                   // How far a colour may be from what was filmed, in levels.
    int mute;                  // The second whose beep is missing, 0 for none.
} Bringing;

static const Bringing movies[] = {
    { "plain.mp4", 1728, 1116, 60, true, true, 0, 4 },
    { "uneven.mp4", 1728, 1116, 0, true, true, 0, 4 },
    { "silent.mp4", 1728, 1116, 60, true, false, 0, 4 },
    { "onekey.mp4", 3456, 2232, 60, false, false, 0, 4 },
    { "turned.mov", 1728, 1116, 60, false, true, 0, 4 },
    { "hdr.mov", 1728, 1116, 60, false, true, 0, 16 },
    { "hdr10.mov", 1728, 1116, 60, false, true, 0, 16 },
    { "prores.mov", 1728, 1116, 24, false, true, 0, 4 },
    { "odd.mov", 1726, 1114, 30, false, false, 0, 4 },
    { "squeezed.mp4", 1728, 1116, 60, false, true, 0.5, 4 },
    { "hole.mp4", 1728, 1116, 60, true, true, 0, 4, 3 },
};

// Seconds, or -1 where the squares cannot be told apart.
static double stage_time(Pixels p) {
    int ms = 0;
    for (int bit = 0; bit < 20; bit++) {
        int g = px(p, (0.1527777 + 0.6944444 * (bit + 0.5) / 20) * p.w, (0.1418979 + 0.7162041 * (1 - 12.0 / 600)) * p.h).g;
        if (g > 70 && g < 185) return -1;
        ms = ms << 1 | (g > 128);
    }
    return ms / 1000.0;
}

static Adopted adopt_wait(void) {
    __block Adopted a;
    spin(60, ^bool { lens_adopted(&a); return a.phase != WORKING; });
    return a;
}

static NSString *adopted_dir(void) {
    uint8_t path[1024];
    return [[NSString alloc] initWithBytes:path length:lens_adopt_dir(path, sizeof path) encoding:NSUTF8StringEncoding];
}

static void adopt_near(NSString *path, NSString *near) { lens_adopt(bytes(path), strlen(path.UTF8String), bytes(near), strlen(near.UTF8String)); }
static void adopt(NSString *path) { adopt_near(path, folder); }

// The file that a movie is being written to. macOS lets nobody list the folder it is in, but this process has it open.
static NSString *writing(void) {
    char path[MAXPATHLEN];
    for (int fd = 0; fd < 256; fd++)
        if (fcntl(fd, F_GETPATH, path) == 0 && [@(path) hasSuffix:@"movie.bloodshot/screen.mov"]) return @(path);
    return nil;
}

static bool shell(NSString *line) {
    NSTask *t = [NSTask launchedTaskWithExecutableURL:[NSURL fileURLWithPath:@"/bin/sh"] arguments:@[ @"-c", line ] error:NULL terminationHandler:nil];
    [t waitUntilExit];
    return t.terminationStatus == 0;
}

// The largest difference of any colour of `p` from what is there in `was`, on a grid, away from edges.
static int off_from(Pixels p, Pixels was, RGB *worst) {
    int most = 0;
    for (int y = 1; y < 24; y++) for (int x = 1; x < 36; x++) {
        double u = x / 36.0, v = y / 24.0;
        RGB a = px(was, u * was.w, v * was.h);
        bool flat = true;
        for (int k = 0; k < 8; k++) flat &= apart(a, px(was, u * was.w + 6 * cos(k * M_PI / 4), v * was.h + 6 * sin(k * M_PI / 4))) < 3;
        int d = flat ? apart(a, px(p, u * p.w, v * p.h)) : 0;
        if (d > most) most = d, worst[0] = a, worst[1] = px(p, u * p.w, v * p.h);
    }
    return most;
}

static void adopt_all(NSString *where) {
    NSString *(^movie)(const char *) = ^(const char *name) { return [where stringByAppendingPathComponent:@(name)]; };
    __block Pixels real = {};
    read_film(movie("base.mov"), ^(CVPixelBufferRef b, double t) { if (!real.at) real = pixels_copy(b); });
    for (size_t i = 0; i < sizeof movies / sizeof *movies; i++) @autoreleasepool {
        Bringing m = movies[i];
        double began = clock_now();
        adopt(movie(m.file));
        Adopted a = adopt_wait();
        double took = clock_now() - began;
        check(a.phase == DONE && a.w == (uint32_t)m.w && a.h == (uint32_t)m.h && a.sound == m.sound && fabs(a.seconds - 6 - m.first_beep) < 0.05,
              @"%s becomes %ux%u, %.3f s%s, in %.2f s %s", m.file, a.w, a.h, a.seconds, a.sound ? " with sound" : "", took, a.phase == DONE ? "" : last_error().UTF8String);
        if (a.phase != DONE) continue;
        NSString *dir = adopted_dir(), *film = file_in(dir, @"screen.mov");
        AVAssetTrack *was = [[AVURLAsset assetWithURL:[NSURL fileURLWithPath:movie(m.file)]] tracksWithMediaType:AVMediaTypeVideo].firstObject;
        bool same = [stored(film) isEqual:stored(movie(m.file))];
        check(same == m.copied, @"  its pictures are %s", same ? "the very same" : "made anew");
        __block int n = 0, blind = 0, wrong = 0;
        __block double last = -1, at = 0, late = 0;
        read_film(film, ^(CVPixelBufferRef b, double t) {
            Pixels p = pixels_copy(b);
            double seen = stage_time(p);
            free(p.at);
            n++;
            if (seen < 0) { blind++; return; }
            // Shown for the first time no earlier than it was, and no later than one picture.
            double off = t - seen;
            if (off < -0.0015 || off > (m.fps ? 1 / m.fps : 1 / 60.0) + 0.0015 || t <= last) wrong++;
            if (fabs(off) > fabs(late)) late = off, at = t;
            last = t;
        });
        check(blind == 0 && wrong == 0 && n > 0 && (!m.fps || abs(n - (int)(6 * m.fps)) <= 2) && (m.fps || n > 90),
              @"  %d pictures of %.0f, each at its time: %d wrong, %d unread, at most %.1f ms off at %.2f s", n, was.nominalFrameRate * 6, wrong, blind, late * 1000, at);
        if (m.sound) {
            NSArray<NSNumber *> *beeps = beeps_in(film, 1000);
            double most = beeps.count == (m.mute ? 5 : 6) ? 0 : 1;
            for (NSUInteger k = 0; k < beeps.count; k++) most = fmax(most, fabs(beeps[k].doubleValue - m.first_beep - k - (m.mute && k >= (NSUInteger)m.mute)));
            check(most < 0.005, @"  %lu beeps, at most %.1f ms off", beeps.count, most * 1000);
        }
        // As Bloodshot shows it.
        lens_open(bytes(dir), strlen(dir.UTF8String), 1, 0, false, m.sound);
        check(wait_ready(), @"  it opens");
        Style s = bare();
        lens_style(&s);
        Cut all = { 0, a.seconds, 1 };
        lay(&all, 1, 60, 1, nil);
        Pixels shown = still(0, m.w, m.h);
        RGB worst[2] = {};
        int most = off_from(shown, real, worst);
        check(most <= m.off, @"  the colours are at most %d levels off: %d %d %d was %d %d %d", most, worst[1].r, worst[1].g, worst[1].b, worst[0].r, worst[0].g, worst[0].b);
        if (getenv("KEEP")) pixels_save(shown, [@(getenv("KEEP")) stringByAppendingPathComponent:[@(m.file) stringByAppendingString:@".png"]]);
        free(shown.at);
        lens_close();
        lens_adopt_stop();
        check(![NSFileManager.defaultManager fileExistsAtPath:dir], @"  nothing is left of it when nobody takes it");
    }
    for (int k = 0; k < 2; k++) {
        const char *name = k ? "late.mov" : "late.mp4";
        adopt(movie(name));
        Adopted a = adopt_wait();
        __block int n = 0, wrong = 0;
        __block double second = 0;
        if (a.phase == DONE) read_film(file_in(adopted_dir(), @"screen.mov"), ^(CVPixelBufferRef b, double t) {
            Pixels p = pixels_copy(b);
            double seen = stage_time(p);
            free(p.at);
            if (n == 1) second = t;
            wrong += n++ ? fabs(t - seen - 1.2) > 0.02 : t != 0 || seen < 0 || seen > 0.02;
        });
        check(a.phase == DONE && n > 350 && !wrong && fabs(second - 1.2) < 0.04, @"%s shows its first picture from the beginning on, and the next at %.3f s: %d wrong of %d %s", name, second, wrong, n, a.phase == DONE ? "" : last_error().UTF8String);
        lens_adopt_stop();
    }
    struct { const char *file, *why; } bad[] = {
        { "sound.mp4", "There is no picture in “sound.mp4”, only sound." },
        { "broken.mp4", "“broken.mp4” is damaged, or no movie that macOS can play." },
        { "short.mp4", "“short.mp4” is damaged. The end of it is missing." },
        { "hlg.cube", "“hlg.cube” is damaged, or no movie that macOS can play." },
        { "gone.mp4", "“gone.mp4” is damaged, or no movie that macOS can play." },
    };
    for (size_t i = 0; i < sizeof bad / sizeof *bad; i++) {
        adopt(movie(bad[i].file));
        Adopted a = adopt_wait();
        check(a.phase == FAILED && [last_error() isEqual:@(bad[i].why)] && !lens_adopt_dir((uint8_t[1024]) {}, 1024), @"%s", last_error().UTF8String);
    }
    // A disk with 200 KB left.
    NSString *disk = in_folder(@"full"), *image = in_folder(@"full.dmg");
    bool ready = shell([NSString stringWithFormat:@"hdiutil create -quiet -size 3m -fs HFS+ -volname ShotFull '%@' && hdiutil attach -quiet -nobrowse -mountpoint '%@' '%@' && head -c $(($(df -k '%@' | awk 'END { print $4 }') * 1024 - 200000)) /dev/zero > '%@/filler'", image, disk, image, disk, disk]);
    adopt_near(movie("onekey.mp4"), disk);
    Adopted full = adopt_wait();
    check(ready && full.phase == FAILED && [last_error() isEqual:@"The disk is full."], @"with no room left: %s", last_error().UTF8String);
    shell([NSString stringWithFormat:@"hdiutil detach -quiet -force '%@'", disk]);
    // Stopped in the middle.
    adopt(movie("onekey.mp4"));
    spin(20, ^bool { Adopted a; lens_adopted(&a); return a.progress > 0.2; });
    NSString *room = writing().stringByDeletingLastPathComponent.stringByDeletingLastPathComponent;
    lens_adopt_stop();
    Adopted a;
    lens_adopted(&a);
    check(room.length && a.phase == IDLE && spin(5, ^bool { return ![NSFileManager.defaultManager fileExistsAtPath:room]; }), @"what was stopped in the middle leaves nothing in %@", room);
    free(real.at);
    printf("%s: adopt, %d of %d checks passed\n", failures ? "FAIL" : "PASS", checks - failures, checks);
}

// How long one movie takes to open, and to show any second of it. For choosing `FAR` in adopt.m.
static void adopt_bench(NSString *film) {
    double began = clock_now();
    adopt(film);
    Adopted a = adopt_wait();
    if (a.phase != DONE) { printf("%s\n", last_error().UTF8String); failures++; return; }
    printf("a recording after %.2f s: %ux%u, %.1f s\n", clock_now() - began, a.w, a.h, a.seconds);
    NSString *dir = adopted_dir();
    began = clock_now();
    lens_open(bytes(dir), strlen(dir.UTF8String), 1, 0, false, a.sound);
    wait_ready();
    printf("ready to edit after %.2f s\n", clock_now() - began);
    Style s = bare();
    lens_style(&s);
    Cut all = { 0, a.seconds, 1 };
    lay(&all, 1, 60, 1, nil);
    double worst = 0, sum = 0;
    for (int i = 0; i < 40; i++) {
        double t = fmod(i * 0.618034 * a.seconds, a.seconds - 0.1);
        began = clock_now();
        free(still(t, 1280, 720).at);
        double took = clock_now() - began;
        worst = fmax(worst, took), sum += took / 40;
    }
    printf("a picture from anywhere: %.0f ms on average, %.0f ms at most\n", sum * 1000, worst * 1000);
    lens_close();
    lens_adopt_stop();
}

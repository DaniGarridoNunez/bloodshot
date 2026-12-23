// An export that is told late where its file goes, or that it goes to another disk.

static bool ends(double seconds, Job *j) {
    return spin(seconds, ^bool { lens_job(j); return j->phase != WORKING && j->phase != FINISHING; });
}

static int frames_in(NSString *path) {
    __block int n = 0;
    read_film(path, ^(CVPixelBufferRef b, double t) { n++; });
    return n;
}

static void put_old(NSString *path) { [@"old" writeToFile:path atomically:NO encoding:NSUTF8StringEncoding error:NULL]; }
static bool still_old(NSString *path) { return [[NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:NULL] isEqual:@"old"]; }

static const Export small_film = { 640, 400, 60, HEVC, 0.5f };
static const Cut one_second = { 1, 2, 1 };

static NSString *landed(void) {
    uint8_t path[1024];
    return [[NSString alloc] initWithBytes:path length:lens_export_path(path, sizeof path) encoding:NSUTF8StringEncoding];
}

// Makes a film that must not take the place of another, and ends once it is made and still has no place.
static void film_anew(void) {
    begin_export(&small_film, NULL);
    spin(20, ^bool { Job k; lens_job(&k); return k.phase == FINISHING && k.progress == 1; });
}

// Nobody was asked whether the file at `path` may go. `folder` is where it lies.
static void beside(NSString *path, NSString *where) {
    Job j;
    NSString *second = [path stringByReplacingOccurrencesOfString:@".mp4" withString:@" (2).mp4"], *third = [path stringByReplacingOccurrencesOfString:@".mp4" withString:@" (3).mp4"];
    film_anew();
    // Another program, or an agent, took the name while this one was made.
    put_old(path);
    lens_export_to(bytes(path), strlen(path.UTF8String), false);
    ends(20, &j);
    check(j.phase == DONE && still_old(path) && [landed() isEqual:second] && frames_in(second) == 60 && j.bytes > 1000, @"a name that was taken meanwhile is left alone %@, and the video lies beside it: %@", where, landed().lastPathComponent);
    begin_export(&small_film, NULL);
    lens_export_to(bytes(path), strlen(path.UTF8String), false);
    ends(20, &j);
    check(j.phase == DONE && still_old(path) && [landed() isEqual:third] && frames_in(third) == 60 && frames_in(second) == 60, @"and so does the next: %@", landed().lastPathComponent);
}

static void late(void) {
    Style s = full_style();
    lens_style(&s);
    lay(&one_second, 1, 60, 1, NULL);
    NSString *path = in_folder(@"late.mp4");
    put_old(path);
    Job j;
    begin_export(&small_film, NULL);
    bool waits = spin(20, ^bool { Job k; lens_job(&k); return k.phase == FINISHING && k.progress == 1; }) && !spin(0.3, ^bool { Job k; lens_job(&k); return k.phase != FINISHING; });
    check(waits && on_bench() && still_old(path), @"a video that is made before anybody says where it goes waits, and touches nothing");
    double t0 = clock_now();
    lens_export_to(bytes(path), strlen(path.UTF8String), true);
    ends(5, &j);
    check(j.phase == DONE && frames_in(path) == 60 && j.bytes > 1000 && !on_bench(), @"it is there %.0f ms after that, in place of an older file, and leaves nothing behind", (clock_now() - t0) * 1000);

    check([landed() isEqual:path], @"it says where it is");
    beside(in_folder(@"taken.mp4"), @"here");

    begin_export(&small_film, NULL);
    spin(20, ^bool { Job k; lens_job(&k); return k.phase == FINISHING; });
    lens_export_cancel();
    ends(1, &j);
    check(j.phase == IDLE && !on_bench(), @"a video nobody wants any more is gone");

    NSString *gone = in_folder(@"Gone");
    [NSFileManager.defaultManager createDirectoryAtPath:gone withIntermediateDirectories:NO attributes:nil error:NULL];
    begin_export(&(Export) { 3840, 2160, 60, HEVC, 1 }, NULL);
    [NSFileManager.defaultManager removeItemAtPath:gone error:NULL];
    lens_export_to(bytes([gone stringByAppendingPathComponent:@"a.mp4"]), strlen([gone stringByAppendingPathComponent:@"a.mp4"].UTF8String), true);
    ends(5, &j);
    check(j.phase == FAILED && [last_error() isEqual:@"The folder “Gone” does not exist any more."] && !on_bench(), @"a folder that is gone stops it at %.0f%%: %@", j.progress * 100, last_error());
}

static void run(NSString *script) {
    NSTask *t = [NSTask launchedTaskWithExecutableURL:[NSURL fileURLWithPath:@"/bin/sh"] arguments:@[ @"-c", script ] error:NULL terminationHandler:nil];
    [t waitUntilExit];
}

static void other_disk(void) {
    NSString *image = in_folder(@"small.dmg"), *disk = in_folder(@"disk");
    run([NSString stringWithFormat:@"hdiutil create -quiet -size 20m -fs ExFAT -volname VialLate '%@' && hdiutil attach -quiet -nobrowse -mountpoint '%@' '%@'", image, disk, image]);
    NSString *path = [disk stringByAppendingPathComponent:@"there.mp4"];
    put_old(path);
    Job j;
    begin_export(&small_film, path);
    ends(20, &j);
    check(j.phase == DONE && frames_in(path) == 60 && !on_bench(), @"a video goes to another disk %@", j.phase == DONE ? @"" : last_error());
    beside([disk stringByAppendingPathComponent:@"taken.mp4"], @"on another disk");

    // A disk without room for the bench. The video is made where it goes instead.
    run([NSString stringWithFormat:@"dd if=/dev/zero of='%@/fill' bs=1m 2>/dev/null", disk]);
    NSString *here = in_folder(@"here.mp4"), *full = [disk stringByAppendingPathComponent:@".export"];
    Export big = { 1920, 1200, 60, PRORES, 1 };
    lens_export(&big, bytes(full), strlen(full.UTF8String));
    spin(0.3, ^bool { return false; });
    lens_job(&j);
    check(j.phase == WORKING && j.progress == 0, @"without room for it an export waits to hear where it goes");
    lens_export_to(bytes(here), strlen(here.UTF8String), true);
    ends(20, &j);
    check(j.phase == DONE && frames_in(here) == 60, @"and is made on that disk %@", j.phase == DONE ? @"" : last_error());

    put_old(path);
    run([NSString stringWithFormat:@"dd if=/dev/zero of='%@/fill2' bs=1k 2>/dev/null", disk]);
    begin_export(&big, NULL);
    spin(20, ^bool { Job k; lens_job(&k); return k.phase == FINISHING && k.progress == 1; });
    lens_export_to(bytes(path), strlen(path.UTF8String), true);
    ends(20, &j);
    check(j.phase == FAILED && still_old(path) && !on_bench(), @"a disk that is too full says so and keeps its older file: %@", last_error());
    NSArray *left = [[NSFileManager.defaultManager contentsOfDirectoryAtPath:disk error:NULL] sortedArrayUsingSelector:@selector(compare:)];
    check(![left containsObject:@".export"], @"nothing is left there (%@)", [left componentsJoinedByString:@", "]);
    run([NSString stringWithFormat:@"hdiutil detach -quiet -force '%@'", disk]);
}

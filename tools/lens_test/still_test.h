// The pictures that the Finder shows for a recording, and the one of a moment.

static void posters(void) {
    lens_close();
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *before = take_folder, *old_name = in_folder(@"Old.bloodshot"), *new_name = in_folder(@"New.bloodshot");
    [fm copyItemAtPath:take_folder toPath:old_name error:NULL];
    [fm setAttributes:@{ NSFileModificationDate: [NSDate dateWithTimeIntervalSince1970:0] } ofItemAtPath:old_name error:NULL];
    take_folder = old_name;
    open_take();
    wait_ready();
    Style s = full_style();
    lens_style(&s);
    lens_veils(&(Veil) { 0, 12, 0, 0, 1, 1, 0 }, 1);
    lay(&(Cut) { 0, 4, 1 }, 1, 60, 1, NULL);
    NSString *reference = in_folder(@"same.png");
    write_still(2, 1200, 750, reference);

    // As it happens when the editor closes, with a new name given right after.
    double t0 = clock_now();
    lens_poster(2, 1200, 750, bytes(old_name), strlen(old_name.UTF8String));
    lens_close();
    double shut = clock_now() - t0;
    [fm moveItemAtPath:old_name toPath:new_name error:NULL];
    NSString *large = [new_name stringByAppendingPathComponent:@"QuickLook/Preview.jpg"], *small = [new_name stringByAppendingPathComponent:@"QuickLook/Thumbnail.jpg"];
    bool there = spin(10, ^bool { return [fm fileExistsAtPath:small]; });
    double made = clock_now() - t0;
    check(there && shut < 0.05, @"closing takes %.0f ms, and the pictures are there after %.0f ms, although the recording has another name by then", shut * 1000, made * 1000);
    Pixels a = pixels_load(large, 0), b = pixels_load(small, 0), c = pixels_load(reference, 0);
    check(a.w == 1200 && a.h == 750 && b.w == 1024 && b.h == 640, @"they are %dx%d and %dx%d", a.w, a.h, b.w, b.h);
    long off = 0;
    for (int y = 0; y < a.h; y++) for (int x = 0; x < a.w; x++) off += apart(px(a, x, y), px(c, x, y));
    check((double)off / (a.w * a.h) < 3, @"they show what the finished video shows, backdrop and covers and all (%.2f of 255 off)", (double)off / (a.w * a.h));
    NSDate *changed = [fm attributesOfItemAtPath:new_name error:NULL][NSFileModificationDate];
    check(changed.timeIntervalSinceNow > -30 && ![fm fileExistsAtPath:[new_name stringByAppendingPathComponent:@".picture"]], @"the Finder can tell from the recording's own date that they are new, and nothing is left over");
    free(a.at), free(b.at), free(c.at);

    // An agent or the editor hides something while the picture of what was before is made.
    lens_close();
    take_folder = new_name;
    open_take();
    wait_ready();
    lay(&(Cut) { 0, 4, 1 }, 1, 60, 1, NULL);
    NSString *edit = [new_name stringByAppendingPathComponent:@"edit.json"];
    for (NSString *name in @[ @"edit.json", @"waiting-7.json", @"left.json" ]) {
        [@"{}" writeToFile:edit atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        for (NSString *old in @[ large, small ]) [fm removeItemAtPath:old error:NULL];
        lens_poster(2, 1200, 750, bytes(new_name), strlen(new_name.UTF8String));
        [@"{}" writeToFile:[new_name stringByAppendingPathComponent:name] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        // One after the other, so this one is there after that.
        NSString *other = in_folder(@"Other.bloodshot"), *last = [other stringByAppendingPathComponent:@"QuickLook/Thumbnail.jpg"];
        [fm createDirectoryAtPath:other withIntermediateDirectories:YES attributes:nil error:NULL];
        lens_poster(2, 1200, 750, bytes(other), strlen(other.UTF8String));
        bool over = spin(10, ^bool { return [fm fileExistsAtPath:last]; }), keeps = [name isEqual:@"left.json"];
        check(over && [fm fileExistsAtPath:large] == keeps && [fm fileExistsAtPath:small] == keeps, keeps ? @"another file of the recording is no reason to go without" : @"a picture of an edit that is not the last any more is not left there (%@)", name);
        [fm removeItemAtPath:other error:NULL];
        [fm removeItemAtPath:[new_name stringByAppendingPathComponent:@"waiting-7.json"] error:NULL];
    }
    take_folder = before;
    open_take();
    wait_ready();
}

static void one_moment(void) {
    Style s = full_style();
    lens_style(&s);
    lay(&(Cut) { 0, 4, 1 }, 1, 60, 1, NULL);
    double t0 = clock_now();
    NSString *file = in_folder(@"moment.png");
    lens_still(1, 2560, 1600, bytes(file), strlen(file.UTF8String));
    double asked = clock_now() - t0;
    spin(20, ^bool { Job j; lens_stilled(&j); return j.phase != WORKING; });
    double made = clock_now() - t0;
    Pixels p = pixels_load(file, 0);
    check(asked < 0.02 && p.w == 2560 && p.h == 1600, @"a picture as large as the recording holds the app up for %.1f ms and is there after %.0f ms", asked * 1000, made * 1000);
    free(p.at);
    check(!write_still(1, 640, 400, @"/dev/null/a.png") && [last_error() isEqual:@"“a.png” could not be saved in “null”."], @"one that cannot be saved says so: %@", last_error());
}

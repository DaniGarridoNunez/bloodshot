// The drawn backdrops, and the wallpapers of this Mac.

static Style scene(uint32_t kind, uint32_t c0, uint32_t c1, uint32_t c2, uint32_t c3, uint32_t c4, float seed) {
    Style s = bare();
    s.card = (blood_f32x4) { 0.3f, 0.3f, 0.4f, 0.4f };
    s.bg_kind = kind, s.bg0 = rgb(c0), s.bg1 = rgb(c1), s.bg2 = rgb(c2), s.bg3 = rgb(c3), s.bg4 = rgb(c4), s.bg_seed = seed;
    s.aspect = 1.6f;
    return s;
}

// How far two pictures of one shape are apart on average outside of the card, which lies in the middle.
static double around_card(Pixels a, Pixels b) {
    double sum = 0;
    long n = 0;
    for (int y = 0; y < b.h; y++) for (int x = 0; x < b.w; x++) {
        double u = (x + 0.5) / b.w, v = (y + 0.5) / b.h;
        if (u > 0.27 && u < 0.73 && v > 0.27 && v < 0.73) continue;
        sum += apart(px(a, u * a.w, v * a.h), px(b, x, y)), n++;
    }
    return sum / n;
}

// The biggest step between neighbours.
static int sharpest(Pixels p) {
    int most = 0;
    for (int y = 0; y < p.h; y++) for (int x = 4; x < p.w; x++) if (y < p.h / 4 || y > p.h * 3 / 4) most = MAX(most, apart(px(p, x, y), px(p, x - 4, y)));
    return most;
}

static void scenes(void) {
    enum { W = 160, H = 100 };
    Style all[] = {
        scene(BG_SILK, 0x0B0C1C, 0x1B1D3E, 0x343873, 0x6A6FB8, 0xC9CCF2, 0.18f), scene(BG_WAVES, 0x06123A, 0x0B3A8C, 0x2C7FD6, 0x8CC4F0, 0xF3E3C8, 0.3f),
        scene(BG_RAYS, 0x2A0F5C, 0x6A2BC0, 0xD94FA8, 0xFF9A7A, 0xFFE3B0, 0.45f), scene(BG_PETALS, 0x0A1424, 0x5A1408, 0xC93A12, 0xF58A1F, 0xFFD08A, 0.2f),
    };
    Pixels small[4];
    for (int k = 0; k < 4; k++) {
        uint8_t *rgba = calloc(W * H, 4);
        double t0 = clock_now();
        bool made = lens_scene(&all[k], W, H, rgba, W * H * 4);
        double took = clock_now() - t0;
        small[k] = pixels_new(W, H);
        int thin = 0;
        for (int i = 0; i < W * H; i++) {
            for (int c = 0; c < 3; c++) small[k].at[i * 4 + c] = rgba[i * 4 + 2 - c];
            thin += rgba[i * 4 + 3] != 255;
        }
        free(rgba);
        lens_style(&all[k]);
        lay(&(Cut) { 0, 2, 1 }, 1, 60, 1, NULL);
        Pixels p = still(0.5, 1920, 1200);
        double off = around_card(p, small[k]);
        check(made && !thin && off < 7, @"backdrop %d in small, made in %.1f ms, looks like the one behind the picture (%.1f of 255 apart)", all[k].bg_kind, took * 1000, off);
        int sharp = sharpest(p);
        all[k].bg_blur = 0.6f;
        lens_style(&all[k]);
        Pixels soft = still(0.5, 1920, 1200);
        check(sharp > 25 && sharpest(soft) < sharp / 2, @"it has edges, which its blur takes away (%d, then %d)", sharp, sharpest(soft));
        free(p.at), free(soft.at);
    }
    double least = 255;
    for (int a = 0; a < 4; a++) for (int b = 0; b < a; b++) least = MIN(least, around_card(small[a], small[b]));
    check(least > 20, @"no two are alike (%.0f of 255 apart)", least);
    uint8_t rgba[4 * 4 * 4];
    Style flat = bare();
    check(!lens_scene(&flat, 4, 4, rgba, sizeof rgba) && !lens_scene(&all[0], 4, 4, rgba, 8), @"there is none of a plain colour, nor where there is no room for it");
    for (int k = 0; k < 4; k++) free(small[k].at);
}

static double bright(const uint8_t *rgba, size_t n) {
    double sum = 0;
    for (size_t i = 0; i < n; i++) sum += 0.2126 * rgba[i * 4] + 0.7152 * rgba[i * 4 + 1] + 0.0722 * rgba[i * 4 + 2];
    return sum / n;
}

static void wallpapers(void) {
    enum { W = 124, H = 80 };
    uint8_t *rgba = calloc(W * H, 4);
    uint8_t path[1024];
    check(lens_wall_take(rgba, W * H * 4) == -2 && !lens_wall(0, path, sizeof path), @"there are no wallpapers before somebody asks");
    double t0 = clock_now();
    lens_walls(W, H);
    double asked = clock_now() - t0;
    NSMutableDictionary<NSNumber *, NSNumber *> *lights = NSMutableDictionary.new;
    __block bool known = true;
    bool over = spin(30, ^bool {
        int32_t i;
        while ((i = lens_wall_take(rgba, W * H * 4)) >= 0) {
            uint8_t name[1024];
            known = known && lens_wall(i, name, sizeof name);
            lights[@(i)] = @(bright(rgba, W * H));
        }
        return i == -2;
    });
    NSMutableArray<NSString *> *paths = NSMutableArray.new;
    for (size_t n; (n = lens_wall((uint32_t)paths.count, path, sizeof path));) [paths addObject:[[NSString alloc] initWithBytes:path length:n encoding:NSUTF8StringEncoding]];
    check(over && known && paths.count > 0 && asked < 0.02, @"%lu wallpapers of this Mac came in %.1f s, and asking for them took %.1f ms", paths.count, clock_now() - t0, asked * 1000);
    check(lights.count == paths.count && [NSSet setWithArray:paths].count == paths.count, @"each has a picture, and none is there twice");
    int nights = 0, darker = 0;
    for (NSUInteger i = 0; i < paths.count; i++) if ([paths[i] hasSuffix:@"#1"]) nights++, darker += lights[@(i)].doubleValue < lights[@(i - 1)].doubleValue && [paths[i] isEqual:[paths[i - 1] stringByAppendingString:@"#1"]];
    check(nights == darker, @"the ones for the night are darker than those for the day before them (%d of %d)", darker, nights);
    int apple = 0;
    for (NSString *p in paths) apple += [p hasPrefix:@"/System/Library/"] || [p hasPrefix:@"/Library/Desktop Pictures/"] || [p containsString:@"/com.apple.mobileAssetDesktop/"];
    check(apple == (int)paths.count, @"all lie where macOS keeps them");
    printf("%s\n", [paths componentsJoinedByString:@"\n"].UTF8String);

    // The one behind the picture is the one that was chosen, by day and by night.
    for (NSUInteger i = 0; i < paths.count; i++) {
        if (i && !([paths[i] hasSuffix:@"#1"])) continue;
        lens_picture(bytes(paths[i]), strlen(paths[i].UTF8String), W, H, rgba, W * H * 4);
        Style s = scene(BG_IMAGE, 0, 0, 0, 0, 0, 0);
        s.aspect = (float)W / H;
        lens_backdrop(bytes(paths[i]), strlen(paths[i].UTF8String));
        lens_style(&s);
        Pixels small = pixels_new(W, H);
        for (int k = 0; k < W * H; k++) for (int c = 0; c < 3; c++) small.at[k * 4 + c] = rgba[k * 4 + 2 - c];
        Pixels p = still(0.5, 1240, 800);
        double off = around_card(p, small);
        check(off < 8, @"%@ is the one behind the picture (%.1f of 255 apart)", paths[i].lastPathComponent, off);
        free(p.at), free(small.at);
    }
    lens_backdrop((Bytes)"", 0);
    lens_walls(W, H);
    lens_close();
    check(lens_wall_take(rgba, W * H * 4) == -2 && !lens_wall(0, path, sizeof path), @"a recording that closes stops looking for them");
    open_take();
    wait_ready();
    free(rgba);
}

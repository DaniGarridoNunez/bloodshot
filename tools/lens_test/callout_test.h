// The part of compose_test.m that checks words and arrows on the picture.

// Puts `list` on the picture, of which each that is no arrow takes the next of `words`.
static void point_out(const Callout *list, size_t n, NSArray<NSString *> *words) {
    NSMutableData *all = [NSMutableData dataWithBytes:list length:n * sizeof *list], *bytes = [NSMutableData data];
    for (size_t i = 0, w = 0; i < n; i++) {
        Callout *c = (Callout *)all.mutableBytes + i;
        if (c->kind == CALL_ARROW) continue;
        NSData *d = [words[w++] dataUsingEncoding:NSUTF8StringEncoding];
        c->from = (uint32_t)bytes.length, c->len = (uint32_t)d.length;
        [bytes appendData:d];
    }
    lens_callouts(all.bytes, n, bytes.bytes, bytes.length);
}

static CGRect pointed(double t, uint32_t w, uint32_t h, const Callout *list, size_t n, NSArray<NSString *> *words) {
    point_out(list, n, words);
    Pixels with = still(t, w, h);
    lens_callouts(NULL, 0, NULL, 0);
    Pixels without = still(t, w, h);
    int x0 = with.w, y0 = with.h, x1 = 0, y1 = 0;
    // Enough to leave their shadow out.
    for (int y = 0; y < with.h; y++) for (int x = 0; x < with.w; x++) if (apart(px(with, x, y), px(without, x, y)) > 100) x0 = MIN(x0, x), y0 = MIN(y0, y), x1 = MAX(x1, x + 1), y1 = MAX(y1, y + 1);
    CGRect r = x1 > x0 ? CGRectMake(x0, y0, x1 - x0, y1 - y0) : CGRectZero;
    free(with.at);
    free(without.at);
    return r;
}

static bool near_to(double a, double b, double by) { return fabs(a - b) <= by; }

// How light a colour is to the eye, linear.
static double light(RGB c) {
    double (^part)(int) = ^(int v) { return pow(v / 255.0, 2.2); };
    return 0.2126 * part(c.r) + 0.7152 * part(c.g) + 0.0722 * part(c.b);
}

static void words_stand(void) {
    const int W = 1920, H = 1200;
    Cut all = { 0, 4, 1 };
    Style s = bare();
    lens_style(&s);
    __block float zoom = 1, cam = 0;
    void (^shape)(Frame *, uint32_t) = ^(Frame *f, uint32_t i) { f->zoom = zoom, f->cx = zoom > 1 ? 0.4f : 0.5f, f->cy = zoom > 1 ? 0.45f : 0.5f, f->cam_alpha = cam > 0, f->cam_h = cam, f->cam_w = cam * H / W, f->cam_x = f->cam_y = 0.5f; };
    lay(&all, 1, 60, 1, shape);

    Callout one = { .a = 1, .b = 2, .x = 0.45f, .y = 0.5f, .size = 0.05f, .wide = 12, .rgb = 0xFF453A, .kind = CALL_PLATE };
    NSString *brief = @"Press this";
    Block set;
    Caret at[64];
    lens_letters(bytes(brief), brief.length, one.wide, at, 64, &set);
    double em = one.size * H;
    CGRect r = pointed(1.5, W, H, &one, 1, @[ brief ]);
    check(near_to(CGRectGetMidX(r), one.x * W, 1.5) && near_to(CGRectGetMidY(r), one.y * H, 1.5), @"words stand around their point (%.0f, %.0f)", CGRectGetMidX(r), CGRectGetMidY(r));
    check(near_to(r.size.width, set.w * em, 2) && near_to(r.size.height, set.h * em, 2), @"their plate is as large as the editor was told (%.0f by %.0f, %.1f by %.1f)", r.size.width, r.size.height, set.w * em, set.h * em);

    // The editor frames the plate, so it has to be there to the pixel at every zoom.
    for (int i = 0; i < 3; i++) {
        zoom = (float[]) { 1.4f, 2, 2.6f }[i];
        lay(&all, 1, 60, 1, shape);
        r = pointed(1.5, W, H, &one, 1, @[ brief ]);
        double x = (one.x - 0.4) * zoom + 0.5, y = (one.y - 0.45) * zoom + 0.5;
        check(near_to(CGRectGetMidX(r), x * W, 2) && near_to(CGRectGetMidY(r), y * H, 2) && near_to(r.size.width, set.w * em * zoom, 3), @"zoomed %.1f times they stay on their point and grow with it", zoom);
    }

    // At twice the size and twice as near, the way from the plate to a letter is as short as at rest.
    for (int i = 0; i < 2; i++) {
        zoom = i ? 2 : 1;
        lay(&all, 1, 60, 1, shape);
        int w = i ? 3840 : W, h = i ? 2400 : H;
        double scale = zoom * h * one.size, y = ((one.y - (i ? 0.45 : 0.5)) * zoom + 0.5) * h;
        // Through the stem of the P.
        double x = ((one.x - (i ? 0.4 : 0.5)) * zoom + 0.5) * w - (set.w / 2 - 0.4) * scale;
        point_out(&one, 1, @[ brief ]);
        Pixels p = still(1.5, w, h);
        int between = 0, white = 0;
        for (int k = 0; k < 0.4 * scale; k++) {
            int g = px(p, x + k, y + 0.2 * scale).g;
            white += g > 245, between += g > 85 && g <= 245;
        }
        check(white >= 0.08 * scale && between <= 4, @"a letter is sharp %s (%d pixels of it, %d at its edges)", i ? "close up in 4K" : "at rest", white, between);
        free(p.at);
    }
    zoom = 1;

    cam = 0.3f;
    lay(&all, 1, 60, 1, shape);
    Veil lamp = { 0, 4, 0.2f, 0.2f, 0.05f, 0.05f, 1 };
    lens_veils(&lamp, 1);
    Callout two[] = { one, one };
    two[1].x = 0.8f, two[1].y = 0.8f, two[0].x = two[0].y = 0.5f;
    point_out(two, 2, @[ brief, brief ]);
    Pixels p = still(1.5, W, H);
    check(px(p, 0.5 * W, 0.5 * H - 0.4 * set.h * em).r < 0xE0 || px(p, 0.5 * W, 0.5 * H - 0.4 * set.h * em).g > 0x50, @"the camera stands before them");
    check(apart(px(p, 0.8 * W, 0.8 * H - 0.44 * set.h * em), (RGB) { 0xFF, 0x45, 0x3A }) <= 3, @"what dims the picture does not dim them");
    free(p.at);
    lens_veils(NULL, 0);
    cam = 0;
    lay(&all, 1, 60, 1, shape);

    // All of them at once, some half outside, a long word, a script from the right, and nothing at all.
    Callout edge[] = { one, one, one, one };
    edge[0].x = 0, edge[1].x = 1, edge[1].y = 1, edge[2].y = 0, edge[3].size = 0.5f;
    r = pointed(1.5, W, H, edge, 4, @[ @"Donaudampfschiffahrtsgesellschaftskapitän", @"مرحبا بالعالم", @"👩‍👩‍👧‍👦\n🏳️‍🌈\n\n漢字", @"" ]);
    check(r.origin.x == 0 && CGRectGetMaxX(r) == W && r.origin.y == 0 && CGRectGetMaxY(r) == H, @"they may stand across every edge of the picture");
}

static Block set_in(NSString *words, float wide, Caret *at, size_t cap) {
    Block b;
    lens_letters(bytes(words), strlen(words.UTF8String), wide, at, cap, &b);
    return b;
}

static void words_set(void) {
    Caret at[256];
    Block b = set_in(@"One\ntwo", 20, at, 256);
    check(b.carets == 8 && at[3].row == 0 && at[3].x > 0 && at[4].row == 1 && at[4].at == 4 && near_to(at[4].x, -at[7].x, 0.01), @"each line stands in the middle, and a caret on either side of the break");
    Block empty = set_in(@"", 20, at, 256);
    check(empty.carets == 1 && at[0].at == 0 && near_to(at[0].x, 0, 0.01) && near_to(b.h - empty.h, b.step, 0.001), @"nothing yet has one caret in the middle, on one line");
    Block open = set_in(@"One\n", 20, at, 256);
    check(open.carets == 5 && at[4].row == 1 && open.h == b.h, @"a break at the end opens a line");
    check(set_in(@"One ", 20, at, 256).carets == 5 && at[4].x > at[3].x + 0.1, @"a space at the end moves the caret on");

    NSString *full = @"A spring lands where it was sent, at any frame rate, and that is what makes it feel right.";
    b = set_in(full, 10, at, 256);
    bool in_order = true, inside = true;
    for (uint32_t i = 1; i < b.carets; i++) {
        in_order = in_order && at[i].at > at[i - 1].at && at[i].row >= at[i - 1].row && (at[i].row > at[i - 1].row || at[i].x >= at[i - 1].x);
        inside = inside && fabsf(at[i].x) <= 5.4f;
    }
    check(b.carets == full.length + 1 && at[b.carets - 1].row >= 4 && in_order && inside, @"long words break into lines that fit (%u lines)", at[b.carets - 1].row + 1);
    NSString *endless = [@"" stringByPaddingToLength:80 withString:@"W" startingAtIndex:0];
    b = set_in(endless, 10, at, 256);
    check(at[80].row >= 7 && b.w < 11.5, @"a word longer than a line breaks where the line ends");

    // A family is four people and one press of a key.
    NSString *mixed = @"é👩‍👩‍👧‍👦漢";
    b = set_in(mixed, 20, at, 256);
    check(b.carets == 4 && at[1].at == 2 && at[3].at == strlen(mixed.UTF8String), @"what looks like one letter is one step of the caret");
    b = set_in(@"مرحبا", 20, at, 256);
    check(b.carets == 6 && at[0].x > 0.5 && at[5].x < -0.5, @"in Arabic it goes from right to left");
}

static void words_read(void) {
    const int W = 960, H = 600;
    Cut all = { 0, 2, 1 };
    // On nothing but white and nothing but black: beside the picture.
    Style s = bare();
    lay(&all, 1, 60, 1, ^(Frame *f, uint32_t i) { f->src = 1; });
    const uint32_t colours[] = { 0xFFFFFF, 0x1D1D20, 0xFF453A, 0xFFD60A, 0x0A84FF };
    double least = 99;
    for (int white = 0; white < 2; white++) for (int c = 0; c < 5; c++) for (int kind = 0; kind < 3; kind++) {
        s.bg0 = rgb(white ? 0xFFFFFF : 0);
        s.card = (blood_f32x4) { 0, 0, 0.4f, 0.4f };
        lens_style(&s);
        Callout one = { .a = 0, .b = 2, .x = 1.5f, .y = 1.5f, .to_x = 2, .to_y = 1.75f, .size = 0.15f, .wide = 20, .rgb = colours[c], .kind = kind };
        point_out(&one, 1, kind == CALL_ARROW ? @[] : @[ @"HHH" ]);
        Pixels p = still(1, W, H);
        double lo = 1, hi = 0;
        CGRect r = kind == CALL_ARROW ? CGRectMake(0.6 * W, 0.55 * H, 0.2 * W, 0.2 * H) : CGRectMake(0.6 * W - 30, 0.6 * H - 10, 60, 20);
        for (int y = r.origin.y; y < CGRectGetMaxY(r); y++) for (int x = r.origin.x; x < CGRectGetMaxX(r); x++) lo = MIN(lo, light(px(p, x, y))), hi = MAX(hi, light(px(p, x, y)));
        least = MIN(least, (hi + 0.05) / (lo + 0.05));
        free(p.at);
    }
    check(least >= 3, @"every colour can be read on white and on black (%.1f to 1 at the least)", least);
}

static void callouts_come(void) {
    const int W = 960, H = 600;
    Style s = bare();
    lens_style(&s);
    Callout text = { .a = 1, .b = 2, .x = 0.5f, .y = 0.5f, .size = 0.1f, .wide = 12, .rgb = 0xFF453A, .kind = CALL_PLATE }, arrow = { .a = 1, .b = 2, .x = 0.2f, .y = 0.8f, .to_x = 0.8f, .to_y = 0.8f, .rgb = 0xFF453A, .kind = CALL_ARROW };
    for (int fast = 0; fast < 2; fast++) {
        Cut c = { 0, 4, fast ? 2 : 1 };
        lay(&c, 1, 60, 1, NULL);
        double from = 1 / c.speed, to = 2 / c.speed;
        CGRect whole = pointed((from + to) / 2, W, H, &text, 1, @[ @"Press" ]);
        double w[] = { pointed(from - 0.45, W, H, &text, 1, @[ @"Press" ]).size.width, pointed(from - 0.36, W, H, &text, 1, @[ @"Press" ]).size.width, pointed(from - 0.27, W, H, &text, 1, @[ @"Press" ]).size.width,
                       pointed(from, W, H, &text, 1, @[ @"Press" ]).size.width, pointed(to, W, H, &text, 1, @[ @"Press" ]).size.width, pointed(to + 0.22, W, H, &text, 1, @[ @"Press" ]).size.width };
        double full = whole.size.width;
        check(w[0] == 0 && w[1] < full && w[2] > full && near_to(w[3], full, 1) && w[4] == full && w[5] == 0, @"at %.0f times the speed words spring up, stand from their start to their end, and are gone (%.0f %.0f %.0f %.0f %.0f %.0f of %.0f pixels wide)", c.speed, w[0], w[1], w[2], w[3], w[4], w[5], full);
        whole = pointed((from + to) / 2, W, H, &arrow, 1, @[]);
        CGRect none = pointed(from - 0.38, W, H, &arrow, 1, @[]), some = pointed(from - 0.24, W, H, &arrow, 1, @[]), first = pointed(from, W, H, &arrow, 1, @[]), gone = pointed(to + 0.22, W, H, &arrow, 1, @[]);
        check(CGRectIsEmpty(none) && near_to(some.origin.x, whole.origin.x, 1.5) && some.size.width < 0.8 * whole.size.width && some.size.width > 0.2 * whole.size.width && CGRectEqualToRect(first, whole) && CGRectIsEmpty(gone), @"an arrow draws itself from its tail (%.0f of %.0f pixels)", some.size.width, whole.size.width);
    }
}

static void arrows_point(void) {
    const int W = 1920, H = 1200;
    Cut all = { 0, 4, 1 };
    Style s = bare();
    lens_style(&s);
    lay(&all, 1, 60, 1, NULL);
    const struct { const char *way; float x, y, to_x, to_y; } ways[] = { { "right", 0.2f, 0.5f, 0.7f, 0.5f }, { "left", 0.8f, 0.5f, 0.3f, 0.5f }, { "down", 0.5f, 0.2f, 0.5f, 0.7f }, { "a little up", 0.5f, 0.5f, 0.505f, 0.49f } };
    for (int i = 0; i < 4; i++) {
        Callout one = { .a = 1, .b = 2, .x = ways[i].x, .y = ways[i].y, .to_x = ways[i].to_x, .to_y = ways[i].to_y, .rgb = 0xFF453A, .kind = CALL_ARROW };
        CGRect r = pointed(1.5, W, H, &one, 1, @[]);
        CGPoint tip = { one.to_x * W, one.to_y * H }, tail = { one.x * W, one.y * H };
        // Its light rim is not told from this light picture.
        double off = i == 0 ? CGRectGetMaxX(r) - tip.x : i == 1 ? CGRectGetMinX(r) - tip.x : i == 2 ? CGRectGetMaxY(r) - tip.y : 0;
        bool there = CGRectContainsPoint(CGRectInset(r, -6, -6), tip) && CGRectContainsPoint(CGRectInset(r, -2, -2), tail);
        bool bent = i < 2 ? r.origin.y < one.y * H - 40 : i == 2 ? r.size.width < 100 : r.size.width < 40;
        check(there && fabs(off) <= 6 && bent, @"an arrow pointing %s ends where it should (%.0f by %.0f pixels, %.0f off)", ways[i].way, r.size.width, r.size.height, off);
    }
    Callout dot = { .a = 1, .b = 2, .x = 0.5f, .y = 0.5f, .to_x = 0.5f, .to_y = 0.5f, .rgb = 0xFF453A, .kind = CALL_ARROW };
    check(pointed(1.5, W, H, &dot, 1, @[]).size.width < 12, @"one without a length is no more than a dot");
}

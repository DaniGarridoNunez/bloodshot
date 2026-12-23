// The part of compose_test.m about showing only a part of the recorded picture.

static int farthest(Pixels a, Pixels b, int x0, int y0, int x1, int y1) {
    int most = 0;
    for (int y = y0; y < y1; y++) for (int x = x0; x < x1; x++) most = MAX(most, apart(px(a, x, y), px(b, x, y)));
    return most;
}

static Pixels part_of(Pixels p, CGRect r) {
    Pixels out = pixels_new(r.size.width, r.size.height);
    for (int y = 0; y < out.h; y++) memcpy(out.at + (size_t)y * out.w * 4, p.at + ((size_t)(r.origin.y + y) * p.w + (int)r.origin.x) * 4, (size_t)out.w * 4);
    return out;
}

// The picture filling the canvas, cut to `r` in recorded pixels.
static Style cut_to(CGRect r) {
    Style s = bare();
    s.crop = (blood_f32x4) { r.origin.x / SCREEN_W, r.origin.y / SCREEN_H, r.size.width / SCREEN_W, r.size.height / SCREEN_H };
    s.aspect = r.size.width / r.size.height;
    s.cur_pt = 2 / r.size.height;
    return s;
}

static void cropped(void) {
    Cut all = { 0, 2, 1 };
    lens_veils(NULL, 0);
    lay(&all, 1, 60, 1, NULL);
    Style s = bare();
    lens_style(&s);
    Pixels whole = still(0.5, SCREEN_W, SCREEN_H);

    // Pixel for pixel what was recorded there, edges and all. Text, patches and the lower right corner.
    CGRect rects[] = { { { 200, 620 }, { 900, 400 } }, { { 516, 290 }, { 402, 218 } }, { { 1660, 1000 }, { 900, 600 } } };
    for (int i = 0; i < 3; i++) {
        s = cut_to(rects[i]);
        lens_style(&s);
        Pixels p = still(0.5, rects[i].size.width, rects[i].size.height), same = part_of(whole, rects[i]);
        // Colours are stored at half the size and drawn from two on each side. At the edge there is one.
        int in = farthest(p, same, 4, 4, p.w - 4, p.h - 4);
        check(in <= 1, @"a crop of %d by %d shows the recorded pixels as they are (off by %d)", p.w, p.h, in);
        free(p.at), free(same.at);
    }
    free(whole.at);

    // Cut along the edges of the green patch, nothing of what lies around it is left: enlarged, made
    // smaller, moving with full motion blur, in a loupe, and next to a cover.
    CGRect green = { { patches[2].x, PATCH_Y }, { PATCH, PATCH } };
    s = cut_to(green);
    s.motion_blur = 1;
    const RGB want = { 0x20, 0xA0, 0x60 };
    struct { const char *how; int size; float zoom, by; int veil; } cases[] = {
        { "enlarged", 1200, 1, 0, -1 }, { "made smaller", 90, 1, 0, -1 }, { "in full motion", 800, 1, 0.03f, -1 }, { "in a loupe", 800, 1, 0, 2 }, { "under a cover", 800, 1, 0, 0 },
    };
    for (size_t i = 0; i < sizeof cases / sizeof *cases; i++) {
        typeof(cases[0]) c = cases[i];
        lens_style(&s);
        // `reel` lets what hides reach past the edge, and a loupe only up to it.
        lens_veils(&(Veil) { 0, 2, c.veil ? 0 : -0.1f, 0.4f, 0.4f, 0.3f, MAX(c.veil, 0) }, c.veil >= 0);
        lay(&all, 1, 60, 1, ^(Frame *f, uint32_t k) { f->zoom = c.zoom + k * c.by, f->cx = f->cy = 0.5f - 0.004f * (c.by > 0) * k; });
        Pixels p = still(0.4, c.size, c.size);
        int most = 0;
        // A cover is a step away from the colours around it, and those are all green.
        // Of the loupe, what is inside its rim.
        CGRect in = c.veil == 2 ? CGRectMake(4, 224, 630, 430) : CGRectMake(0, 0, p.w, p.h);
        for (int y = in.origin.y; y < CGRectGetMaxY(in); y++) for (int x = in.origin.x; x < CGRectGetMaxX(in); x++) {
            RGB v = px(p, x, y);
            most = MAX(most, c.veil == 0 ? MAX(v.r, v.b) - v.g + 40 : apart(v, want));
        }
        check(most <= 6, @"%s, a crop to one colour is that colour up to its edges (off by %d)", c.how, most);
        if (getenv("SHOW")) pixels_save(p, [@(getenv("SHOW")) stringByAppendingPathComponent:[NSString stringWithFormat:@"crop-%s.png", c.how]]);
        free(p.at);
    }
    lens_veils(NULL, 0);

    // What changes right beside the crop changes nothing in it.
    Cut late = { 7.3, 9.3, 1 };
    s = cut_to(CGRectMake(NUMBER_X, NUMBER_Y + SIDE + 4, SIDE * BITS, 200));
    s.motion_blur = 1;
    lens_style(&s);
    lens_veils((Veil[]) { { 0, 12, 0, 0, 0.3f, 0.5f, 0 }, { 0, 12, 0.6f, 0, 0.3f, 0.4f, 2 } }, 2);
    for (int moving = 0; moving < 2; moving++) {
        void (^dive)(Frame *, uint32_t) = ^(Frame *f, uint32_t i) { f->zoom = 1 + 0.03f * moving * i, f->cy = 0.5f - 0.01f * moving * i; };
        lay(&all, 1, 60, 1, dive);
        Pixels a = still(0.4, 1280, 320);
        lay(&late, 1, 60, 1, dive);
        Pixels b = still(0.4, 1280, 320);
        int most = farthest(a, b, 0, 0, 1280, 320);
        check(most <= 2, @"%s, what changes beside the crop leaves no trace in it (differs by %d)", moving ? "in motion" : "at rest", most);
        free(a.at), free(b.at);
    }
    lens_veils(NULL, 0);

    // The pointer is on what it points at: the middle of the blue patch, seen from the green one.
    s = cut_to(CGRectMake(patches[2].x, PATCH_Y, patches[3].x + PATCH - patches[2].x, PATCH));
    lens_style(&s);
    lay(&all, 1, 60, 1, ^(Frame *f, uint32_t i) { f->cur_x = 340 / 440.0f, f->cur_y = 0.5f, f->cur_alpha = 1; });
    Pixels p = still(0.5, 880, 400);
    RGB tip = px(p, 680 + 8, 200 + 12), beside = px(p, 680 - 6, 200 - 6);
    check(tip.g > 100 && tip.b < 100 && beside.b > 200, @"the pointer lies where it was over the recording");
    free(p.at);
}

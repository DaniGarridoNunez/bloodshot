// The part of compose_test.m for captions that follow the voice, in every look and place.

enum { YELLOW = 0xFFD60A };

static CaptionStyle lettering(uint32_t look, bool tall, float at) {
    return (CaptionStyle) { look, YELLOW, (float[]) { 0.043f, 0.084f, 0.04f }[look], (float[]) { 24, 11, 26 }[look], tall ? 0.12f : 0.06f, tall ? 0.14f : 0.055f, tall ? 0.8f : 0.945f, at };
}

static CGRect standing(double t, int w, int h) {
    float box[4];
    if (!lens_caption(t, (float)w / h, box, 4)) return CGRectZero;
    return CGRectMake(box[0] * w, box[1] * h, box[2] * w, box[3] * h);
}

// How yellow a pixel is. White letters on white paper have none of this.
static int yellow(RGB c) { return MIN(c.r, c.g) - c.b; }

// What is lit up in and around the caption, and how strongly: some 245 when all of a letter is.
static CGRect lit_at(double t, int w, int h, int *most) {
    Pixels p = still(t, w, h);
    CGRect in = CGRectIntersection(CGRectInset(standing(t, w, h), -20, -20), CGRectMake(0, 0, w, h));
    int x0 = w, y0 = h, x1 = 0, y1 = 0;
    *most = 0;
    for (int y = in.origin.y; y < CGRectGetMaxY(in); y++) for (int x = in.origin.x; x < CGRectGetMaxX(in); x++) {
        int much = yellow(px(p, x, y));
        *most = MAX(*most, much);
        if (much >= 30) x0 = MIN(x0, x), y0 = MIN(y0, y), x1 = MAX(x1, x + 1), y1 = MAX(y1, y + 1);
    }
    free(p.at);
    return x1 > x0 ? CGRectMake(x0, y0, x1 - x0, y1 - y0) : CGRectZero;
}

static void paper(void) {
    Style s = bare();
    s.card = (blood_f32x4) { 0.1f, 0.1f, 0.8f, 0.8f };
    s.bg0 = rgb(0xF0F0F0);
    lens_style(&s);
}

// Each word in its place at its time.
static void followed(void) {
    const int W = 1280, H = 800;
    paper();
    Cut all = { 0, 6, 1 };
    lay(&all, 1, 60, 0, NULL);
    Text one = { .a = 1, .b = 4, .kind = 0 };
    for (uint32_t look = 0; look < 3; look++) {
        CaptionStyle c = lettering(look, false, 1);
        lens_lettering(&c);
        speak(&one, @[ @"We put it\nover here" ], 0.5);
        CGRect box = standing(2, W, H), at[5];
        bool inside = true, along = true;
        int least = 255, most;
        for (int i = 0; i < 5; i++) {
            at[i] = lit_at(1.25 + 0.5 * i, W, H, &most);
            least = MIN(least, most);
            inside &= CGRectContainsRect(CGRectInset(box, -2, -2), at[i]);
            if (i % 3) along &= at[i].origin.x > CGRectGetMaxX(at[i - 1]);
        }
        along &= at[3].origin.y > CGRectGetMaxY(at[0]) - 3 && at[3].origin.x < at[2].origin.x;
        check(inside && along && least > 200, @"look %u: five words light up one after the other where they stand", look);
    }

    // The brightest word changes with the first picture that shows its moment, whatever the speed.
    for (int fast = 1; fast <= 3; fast++) {
        Cut c = { 0, 6, fast };
        lay(&c, 1, 60, 0, NULL);
        CaptionStyle style = lettering(0, false, 1);
        lens_lettering(&style);
        speak(&one, @[ @"left right" ], 1);
        int frame = lround(2.0 / fast * 60);
        CGRect box = standing(1.5 / fast, W, H);
        int left[4], right[4];
        for (int i = 0; i < 4; i++) {
            Pixels p = still((frame - 2 + i) / 60.0, W, H);
            left[i] = right[i] = 0;
            for (int y = box.origin.y; y < CGRectGetMaxY(box); y++) for (int x = box.origin.x; x < CGRectGetMaxX(box); x++) {
                int *side = x < box.origin.x + 0.4 * box.size.width ? left : right;
                side[i] = MAX(side[i], yellow(px(p, x, y)));
            }
            free(p.at);
        }
        check(left[1] > right[1] && right[2] > left[2] && left[0] > 150 && right[3] > 150, @"at speed %d a word takes over with its first picture (%d %d %d %d, then %d %d %d %d)", fast, left[0], left[1], left[2], left[3], right[0], right[1], right[2], right[3]);
    }
    lay(&all, 1, 60, 0, NULL);

    // The way back to where nothing was lit up.
    say(&one, @[ @"We put it\nover here" ]);
    int most;
    lit_at(2, W, H, &most);
    check(most < 5, @"nothing is lit where nobody asked for it");

    // The preview and the file.
    speak(&one, @[ @"We put it\nover here" ], 0.5);
    double worst = 99;
    for (double t = 1.96; t < 2.05; t += 1 / 60.0) {
        lens_seek(t);
        Pixels a = keep_newest(W, H), b = still(t, W, H);
        worst = fmin(worst, a.at ? psnr(a, b) : 0);
        free(a.at);
        free(b.at);
    }
    check(worst > 60, @"the preview shows the same light as the file (PSNR %.1f dB)", worst);
}

// Scripts without spaces, from right to left, and signs that have colours of their own.
static void scripts(void) {
    const int W = 1280, H = 800;
    paper();
    Cut all = { 0, 6, 1 };
    lay(&all, 1, 60, 0, NULL);
    Text one = { .a = 1, .b = 5, .kind = 0 };
    int most;
    for (uint32_t look = 0; look < 3; look++) {
        CaptionStyle c = lettering(look, false, 1);
        lens_lettering(&c);
        speak(&one, @[ @"مرحبا بكم في الفيديو" ], 0.5);
        CGRect first = lit_at(1.25, W, H, &most), last = lit_at(2.75, W, H, &most);
        check(first.size.width > 10 && last.size.width > 10 && first.origin.x > CGRectGetMaxX(last), @"look %u: Arabic lights up from right to left", look);

        // Three words of Japanese, with no space between them.
        NSString *line = @"今日は動画を作ります";
        NSData *d = [line dataUsingEncoding:NSUTF8StringEncoding];
        Text t = { .a = 1, .b = 5, .from = 0, .len = (uint32_t)d.length, .kind = 0 };
        Beat beats[] = { { 1, 0, 0 }, { 2, 9, 0 }, { 3, 18, 0 } };
        lens_labels(&t, 1, beats, 3, d.bytes, d.length);
        CGRect a = lit_at(1.5, W, H, &most), b = lit_at(2.5, W, H, &most), e = lit_at(3.5, W, H, &most);
        check(a.size.width > 20 && CGRectGetMaxX(a) <= b.origin.x + 2 && CGRectGetMaxX(b) <= e.origin.x + 2 && fabs(a.size.width - b.size.width) < 0.3 * a.size.width, @"look %u: Japanese lights up word by word", look);

        speak(&one, @[ @"🎬 action" ], 1);
        Pixels on = still(1.5, W, H), off = still(2.5, W, H);
        CGRect box = standing(1.5, W, H);
        double wide = (look == 1 ? 0.084 : 0.042) * H;
        int other = 0;
        for (int y = box.origin.y; y < CGRectGetMaxY(box); y++) for (int x = box.origin.x; x < box.origin.x + wide; x++) other = MAX(other, apart(px(on, x, y), px(off, x, y)));
        free(on.at);
        free(off.at);
        check(other == 0, @"look %u: an emoji keeps its colours", look);

        // One word longer than a line, which is made smaller before it is broken.
        for (int tall = 0; tall < 2; tall++) {
            int w = tall ? 720 : W, h = tall ? 1280 : H;
            CaptionStyle s = lettering(look, tall, 1);
            lens_lettering(&s);
            speak(&one, @[ @"Donaudampfschifffahrtsgesellschaft" ], 1);
            CGRect r = standing(1.5, w, h), seen = lit_at(1.5, w, h, &most);
            check(r.origin.x >= s.side * w - 1 && CGRectGetMaxX(r) <= (1 - s.side) * w + 1 && seen.size.width > 0.3 * w && CGRectContainsRect(CGRectInset(r, -2, -2), seen), @"look %u: a very long word fits a %s video (%.0f of %d pixels)", look, tall ? "tall" : "wide", r.size.width, w);
        }
    }
}

// Where they stand, and that they keep clear of the camera.
static void placed(void) {
    paper();
    Cut all = { 0, 2, 1 };
    const int sizes[][2] = { { 1280, 720 }, { 720, 720 }, { 720, 1280 } };
    Text both[] = { { .a = 0, .b = 2, .kind = 0 }, { .a = 0, .b = 2, .kind = 1 } };
    NSString *words = @"Drag the edge of a clip\nto make it shorter.", *few = @"Drag the edge\nof a clip";
    int away = 0, off = 0, over = 0, out = 0, tried = 0, keys = 0;
    for (int k = 0; k < 3; k++) for (uint32_t look = 0; look < 3; look++) for (int place = 0; place < 3; place++) {
        int w = sizes[k][0], h = sizes[k][1];
        CaptionStyle s = lettering(look, k == 2, place / 2.0f);
        lens_lettering(&s);
        lay(&all, 1, 60, 0, NULL);
        CGRect ink = drawn(1, w, h, both, @[ look == 1 ? few : words ]);
        say(both, @[ look == 1 ? few : words ]);
        CGRect box = standing(1, w, h);
        // Bold letters have an edge that reaches out of the box, and none fills it to the top.
        double slack = 0.5 * s.em * MIN(w, h);
        off += !CGRectContainsRect(CGRectInset(box, -slack, -slack), ink) || fabs(CGRectGetMidX(ink) - CGRectGetMidX(box)) > 0.12 * box.size.width || ink.size.width < 0.7 * box.size.width;
        double want = place == 0 ? s.top * h : place == 1 ? (s.top + s.bottom) / 2 * h : s.bottom * h, got = place == 0 ? box.origin.y : place == 1 ? CGRectGetMidY(box) : CGRectGetMaxY(box);
        away += fabs(want - got) > 1.5;

        // The camera anywhere.
        for (int x = 0; x < 3; x++) for (int y = 0; y < 3; y++) for (int big = 0; big < 2; big++) {
            float ch = (k == 2 ? 0.16f : 0.24f) * (big ? 1.5f : 1), cw = ch * h / w, cx = 0.04f + cw / 2 + x * (0.92f - cw) / 2, cy = 0.04f + ch / 2 + y * (0.92f - ch) / 2;
            lay(&all, 1, 60, 0, ^(Frame *f, uint32_t i) { f->cam_alpha = 1, f->cam_h = ch, f->cam_w = cw, f->cam_x = cx, f->cam_y = cy; });
            CGRect cam = CGRectMake((cx - cw / 2) * w, (cy - ch / 2) * h, cw * w, ch * h), at = standing(1, w, h);
            over += CGRectIntersectsRect(CGRectInset(cam, 1, 1), at);
            out += at.origin.x < 0.02 * w || CGRectGetMaxX(at) > 0.98 * w || at.origin.y < s.top * h - 1 || CGRectGetMaxY(at) > s.bottom * h + 1;
            tried++;
        }
        lay(&all, 1, 60, 0, NULL);
        // Pressed keys stay at the bottom, and only make way for a caption that is there too.
        CGRect pair = drawn(1, w, h, both, @[ look == 1 ? few : words, @"⌘K" ]);
        keys += place < 2 ? CGRectGetMaxY(pair) < s.bottom * h - 2 : pair.origin.y > box.origin.y - 0.08 * MIN(w, h);
    }
    check(off == 0, @"every look stands where the editor is told it does (%d of 27 do not)", off);
    check(away == 0, @"at the top, in the middle and at the bottom in every shape of video (%d of 27 do not)", away);
    check(over == 0 && out == 0, @"none lies over the camera, wherever that is, or leaves its room (%d and %d of %d)", over, out, tried);
    check(keys == 0, @"pressed keys keep their place beside them (%d of 27 do not)", keys);
}

// Over words and arrows on the picture, and as large on a part of the picture as on all of it.
static void together(void) {
    const int W = 1280, H = 800;
    Cut all = { 0, 2, 1 };
    lay(&all, 1, 60, 0, NULL);
    Text one = { .a = 0, .b = 2, .kind = 0 };
    NSArray *said = @[ @"We put it over here" ];
    // Wide enough to reach out of the caption on both sides.
    Callout note = { .a = 0, .b = 2, .x = 0.5f, .size = 0.09f, .wide = 40, .rgb = 0xFF453A, .kind = CALL_PLATE };
    int differ = 0, hidden = 0, under = 0;
    for (uint32_t look = 0; look < 3; look++) {
        CaptionStyle c = lettering(look, false, 1);
        lens_lettering(&c);
        CGRect whole = CGRectZero, light = CGRectZero;
        for (int cut = 0; cut < 2; cut++) {
            Style s = bare();
            s.card = (blood_f32x4) { 0.1f, 0.1f, 0.8f, 0.8f };
            s.bg0 = rgb(0xF0F0F0);
            if (cut) s.crop = (blood_f32x4) { 0.25f, 0.25f, 0.5f, 0.5f };
            lens_style(&s);
            speak(&one, said, 0.1);
            CGRect box = standing(1.9, W, H);
            int most;
            CGRect lit = lit_at(1.9, W, H, &most);
            if (cut) differ += !CGRectEqualToRect(box, whole) || !CGRectEqualToRect(lit, light); else whole = box, light = lit;

            note.y = (CGRectGetMidY(box) / H - 0.1f) / 0.8f;
            point_out(&note, 1, @[ @"This is a note as wide as it gets" ]);
            Pixels p = still(1.9, W, H);
            // Its plate goes on beside the caption, and the word in the light is as bright on it.
            if (getenv("SHOW")) pixels_save(p, [NSString stringWithFormat:@"%s/together-%d-%d.png", getenv("SHOW"), look, cut]);
            int red = 0;
            for (int x = 20; x < 120; x++) red += apart(px(p, box.origin.x - x, CGRectGetMidY(box)), (RGB) { 255, 69, 58 }) < 40;
            hidden += red < 30;
            free(p.at);
            CGRect on = lit_at(1.9, W, H, &most);
            under += most < 200 || !CGRectContainsRect(CGRectInset(on, -2, -2), lit);
            lens_callouts(NULL, 0, NULL, 0);
        }
    }
    check(differ == 0, @"captions are as large and in the same place on a part of the picture (%d of 3 are not)", differ);
    check(hidden == 0 && under == 0, @"a note on the picture and the caption on top of it show at once (%d and %d of 6 do not)", hidden, under);
}

// Captions that follow each other. Nobody can read two at once, and a zoom that makes the camera smaller must not
// send the next one somewhere else.
static void steady(void) {
    paper();
    Cut all = { 0, 4, 1 };
    Text two[] = { { .a = 0, .b = 2, .kind = 0 }, { .a = 2, .b = 4, .kind = 0 } };
    NSArray *words = @[ @"We put it over here", @"and now it is there" ];
    const int sizes[][2] = { { 1280, 720 }, { 720, 720 }, { 720, 1280 } };
    int mixed = 0, moved = 0, stayed = 0, crossed = 0;
    for (int k = 0; k < 3; k++) for (uint32_t look = 0; look < 3; look++) {
        int w = sizes[k][0], h = sizes[k][1];
        CaptionStyle c = lettering(look, k == 2, 1);
        lens_lettering(&c);
        lay(&all, 1, 60, 0, NULL);
        for (int side = 0; side < 2; side++) {
            double t = side ? 2 : 2 - 1 / 60.0;
            say(two, words);
            Pixels both = still(t, w, h);
            // The other one is not there at all.
            say(&(Text) { .a = 0, .b = 4, .kind = 0 }, @[ words[side] ]);
            Pixels alone = still(t, w, h);
            mixed += psnr(both, alone) < 60;
            free(both.at);
            free(alone.at);
        }

        // The camera at the lower right, and from the second caption on only half as large.
        float ch = k == 2 ? 0.16f : 0.3f, cw = ch * h / w;
        c.cam_w = cw, c.cam_h = ch, c.cam_x = 0.97f - cw / 2, c.cam_y = 0.95f - ch / 2;
        lens_lettering(&c);
        for (int away = 0; away < 2; away++) {
            lay(&all, 1, 60, 0, ^(Frame *f, uint32_t i) {
                bool small = i >= 120;
                f->cam_alpha = 1, f->cam_w = small ? cw / 2 : cw, f->cam_h = small ? ch / 2 : ch;
                f->cam_x = 0.97f - f->cam_w / 2, f->cam_y = 0.95f - f->cam_h / 2;
                // It went out of the way of the pointer, to where the captions are not.
                if (away && small) f->cam_y = 0.05f + f->cam_h / 2;
            });
            Text same[] = { two[0], two[1] };
            say(same, @[ words[0], words[0] ]);
            CGRect before = standing(1, w, h), after = standing(3, w, h);
            if (!away) moved += !CGRectEqualToRect(before, after);
            else stayed += CGRectEqualToRect(before, after) && fabs(CGRectGetMidX(before) - w / 2.0) > 1;
        }
        // It goes from the left to the right while one caption shows.
        lay(&all, 1, 60, 0, ^(Frame *f, uint32_t i) { f->cam_alpha = 1, f->cam_w = cw, f->cam_h = ch, f->cam_x = 0.03f + cw / 2 + (0.94f - cw) * fminf(i / 100.0f, 1), f->cam_y = 0.95f - ch / 2; });
        say(&(Text) { .a = 0, .b = 4, .kind = 0 }, @[ words[0] ]);
        CGRect at = standing(1, w, h);
        crossed += !CGRectEqualToRect(at, standing(3, w, h)) || CGRectGetMaxY(at) > (0.95f - ch) * h;
    }
    check(mixed == 0, @"one caption takes over from the other within a frame (%d of 18 do not)", mixed);
    check(moved == 0, @"captions stay in their place while a zoom makes the camera smaller (%d of 9 do not)", moved);
    check(crossed == 0, @"a caption stands above a camera that passes under it (%d of 9 do not)", crossed);
    check(stayed == 0, @"and go back to the middle once the camera has left (%d of 9 do not)", stayed);
}

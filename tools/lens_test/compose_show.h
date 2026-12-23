// The parts of compose_test.m that measure and show rather than check.

static void round_rect(CGContextRef c, uint32_t rgb, CGRect r, double radius) {
    CGPathRef path = CGPathCreateWithRoundedRect(r, radius, radius, NULL);
    CGContextSaveGState(c);
    CGContextAddPath(c, path);
    CGContextClip(c);
    fill(c, rgb, r);
    CGContextRestoreGState(c);
    CGPathRelease(path);
}

// A code editor as somebody would record it, `w` by `h` pixels at two pixels a point.
static Pixels editor(int w, int h, bool light) {
    Pixels p = pixels_new(w, h);
    CGContextRef c = painter(p);
    CGContextScaleCTM(c, 2, 2);
    double W = w / 2.0, H = h / 2.0;
    uint32_t paper = light ? 0xFFFFFF : 0x16171D, side = light ? 0xF3F4F7 : 0x1C1E26, ink = light ? 0x23252E : 0xD7DAE5, faint = light ? 0xA3A8B8 : 0x5B6072, line = light ? 0xE4E6EC : 0x272A35;
    fill(c, paper, CGRectMake(0, 0, W, H));
    fill(c, side, CGRectMake(0, 0, 250, H));
    fill(c, side, CGRectMake(0, 0, W, 44));
    fill(c, line, CGRectMake(250, 44, 0.5, H));
    fill(c, line, CGRectMake(0, 44, W, 0.5));
    for (int i = 0; i < 3; i++) round_rect(c, (uint32_t[]) { 0xFF5F57, 0xFEBC2E, 0x28C840 }[i], CGRectMake(18 + i * 20, 16, 12, 12), 6);
    write_text(c, @"spring.blood — motion", W / 2 - 70, 13, 13, NSFontWeightSemibold, ink);
    NSArray *files = @[ @"motion", @"  spring.blood", @"  curve.blood", @"  follow.blood", @"  package.blood", @"scene", @"  camera.blood", @"  timeline.blood", @"  render.blood", @"tests", @"  spring_tests.blood" ];
    round_rect(c, light ? 0xDDE3F5 : 0x2A2F45, CGRectMake(10, 85, 230, 26), 6);
    for (NSUInteger i = 0; i < files.count; i++) write_text(c, files[i], 22, 62 + i * 27, 13, [files[i] hasPrefix:@" "] ? NSFontWeightRegular : NSFontWeightSemibold, i == 1 ? ink : faint);
    NSArray *code = @[
        @"/// A critically damped spring, solved exactly, so it is the same at any frame rate.", @"namespace motion", @"",
        @"pub struct Spring {", @"    pub at: f32", @"    pub speed: f32 = 0.0", @"    pub to: f32", @"}", @"",
        @"/// Moves `s` on by `dt` seconds. `pace` is how long it takes to get most of the way.",
        @"pub fn Spring.step(mut s: motion.Spring, dt: f32, pace: f32) {", @"    let w = 2.0 / pace", @"    let away = s.at - s.to", @"    let push = (s.speed + w * away) * dt",
        @"    let fade = (0.0 - w * dt).exp()", @"    s.at = s.to + (away + push) * fade", @"    s.speed = (s.speed - w * push) * fade", @"}", @"",
        @"test \"a spring lands where it was sent\" {", @"    let s = motion.Spring { at: 0.0, to: 1.0 }", @"    for i in 0..240 { s.step(1.0 / 60.0, 0.35) }", @"    assert (s.at - 1.0).abs() < 0.001", @"}",
        @"", @"test \"two half steps are one whole step\" {", @"    let a = motion.Spring { at: 0.0, to: 1.0 }", @"    let b = a", @"    a.step(0.02, 0.35)", @"    b.step(0.01, 0.35)", @"    b.step(0.01, 0.35)", @"    assert (a.at - b.at).abs() < 0.0001", @"}" ];
    NSDictionary *word = @{ @"pub": @(light ? 0x8A3FFC : 0xC792EA), @"fn": @(light ? 0x8A3FFC : 0xC792EA), @"let": @(light ? 0x8A3FFC : 0xC792EA), @"struct": @(light ? 0x8A3FFC : 0xC792EA), @"mut": @(light ? 0xD12771 : 0xF78C6C), @"test": @(light ? 0xD12771 : 0xF78C6C),
                            @"assert": @(light ? 0xD12771 : 0xF78C6C), @"for": @(light ? 0x8A3FFC : 0xC792EA), @"in": @(light ? 0x8A3FFC : 0xC792EA), @"namespace": @(light ? 0x8A3FFC : 0xC792EA), @"f32": @(light ? 0x0072C3 : 0x82AAFF) };
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:c flipped:YES];
    NSFont *mono = [NSFont monospacedSystemFontOfSize:15 weight:NSFontWeightRegular];
    double advance = [@"0" sizeWithAttributes:@{ NSFontAttributeName: mono }].width;
    for (NSUInteger i = 0; 70 + i * 28 < H; i++) {
        NSString *s = code[i % code.count];
        double y = 62 + i * 28;
        [[NSString stringWithFormat:@"%3lu", i + 1] drawAtPoint:NSMakePoint(268, y) withAttributes:@{ NSFontAttributeName: mono, NSForegroundColorAttributeName: [NSColor colorWithWhite:light ? 0.72 : 0.33 alpha:1] }];
        bool note = [s hasPrefix:@"///"];
        NSMutableAttributedString *a = [[NSMutableAttributedString alloc] initWithString:s attributes:@{ NSFontAttributeName: mono }];
        uint32_t base = note ? faint : ink;
        [a addAttribute:NSForegroundColorAttributeName value:[NSColor colorWithSRGBRed:(base >> 16) / 255.0 green:(base >> 8 & 255) / 255.0 blue:(base & 255) / 255.0 alpha:1] range:NSMakeRange(0, s.length)];
        if (!note) [[NSRegularExpression regularExpressionWithPattern:@"[A-Za-z0-9_]+" options:0 error:NULL] enumerateMatchesInString:s options:0 range:NSMakeRange(0, s.length) usingBlock:^(NSTextCheckingResult *m, NSMatchingFlags f, BOOL *stop) {
            NSNumber *v = word[[s substringWithRange:m.range]];
            uint32_t rgb = v ? v.unsignedIntValue : isdigit([s characterAtIndex:m.range.location]) ? (light ? 0x198038 : 0xC3E88D) : 0;
            if (rgb) [a addAttribute:NSForegroundColorAttributeName value:[NSColor colorWithSRGBRed:(rgb >> 16) / 255.0 green:(rgb >> 8 & 255) / 255.0 blue:(rgb & 255) / 255.0 alpha:1] range:m.range];
        }];
        [a drawAtPoint:NSMakePoint(268 + 5 * advance, y)];
    }
    CGContextRelease(c);
    return p;
}

// Somebody in front of a wall, as far as a few shapes go.
static Pixels person(void) {
    Pixels p = pixels_new(1920, 1080);
    CGContextRef c = painter(p);
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGGradientRef wall = CGGradientCreateWithColorComponents(space, (CGFloat[]) { 0.86, 0.80, 0.72, 1, 0.42, 0.40, 0.44, 1 }, NULL, 2);
    CGContextDrawRadialGradient(c, wall, CGPointMake(520, 260), 60, CGPointMake(900, 500), 1300, kCGGradientDrawsBeforeStartLocation | kCGGradientDrawsAfterEndLocation);
    CGGradientRelease(wall);
    void (^blob)(uint32_t, uint32_t, CGRect) = ^(uint32_t a, uint32_t b, CGRect r) {
        CGGradientRef g = CGGradientCreateWithColorComponents(space, (CGFloat[]) { (a >> 16) / 255.0, (a >> 8 & 255) / 255.0, (a & 255) / 255.0, 1, (b >> 16) / 255.0, (b >> 8 & 255) / 255.0, (b & 255) / 255.0, 1 }, NULL, 2);
        CGContextSaveGState(c);
        CGContextAddEllipseInRect(c, r);
        CGContextClip(c);
        CGContextDrawLinearGradient(c, g, r.origin, CGPointMake(CGRectGetMaxX(r), CGRectGetMaxY(r)), kCGGradientDrawsBeforeStartLocation | kCGGradientDrawsAfterEndLocation);
        CGContextRestoreGState(c);
        CGGradientRelease(g);
    };
    blob(0x3F6B8F, 0x1F3247, CGRectMake(520, 800, 880, 760));
    blob(0xD9A07E, 0xA96F55, CGRectMake(870, 640, 180, 260));
    blob(0x3A2A24, 0x1C1310, CGRectMake(745, 190, 430, 520));
    blob(0xF0BC9A, 0xC98A69, CGRectMake(780, 270, 360, 470));
    for (int i = 0; i < 2; i++) blob(0x2A1D18, 0x120B09, CGRectMake(860 + i * 160, 470, 34, 38));
    CGContextSetRGBStrokeColor(c, 0.55, 0.22, 0.2, 1);
    CGContextSetLineWidth(c, 11);
    CGContextSetLineCap(c, kCGLineCapRound);
    CGContextAddArc(c, 960, 590, 62, 0.5, M_PI - 0.5, 0);
    CGContextStrokePath(c);
    CGColorSpaceRelease(space);
    CGContextRelease(c);
    return p;
}

static void show_take(NSString *where, bool light) {
    take_folder = where;
    [NSFileManager.defaultManager createDirectoryAtPath:where withIntermediateDirectories:YES attributes:nil error:NULL];
    Pixels screen = editor(3456, 2234, light), cam = person();
    write_film(@"screen.mov", screen, 120, 60, false, 80, ^(Pixels p, int i) {});
    write_film(@"camera.mov", cam, 60, 30, false, 20, ^(Pixels p, int i) {});
    free(screen.at);
    free(cam.at);
    lens_open(bytes(where), strlen(where.UTF8String), 2, 0, false, false);
    wait_ready();
}

typedef struct { const char *name; uint32_t rgb[5]; float seed; } Melt;
static const Melt melts[] = {
    { "crimson", { 0x12060A, 0x7A0F1E, 0xE5304A, 0xFF7A59, 0x2B0B2E }, 0.3f },
    { "dusk", { 0x0B1030, 0x3B2A8C, 0xB04FD0, 0xFF8FA3, 0x1B4F9C }, 0.62f },
    { "mint", { 0xE8FFF6, 0x7FE3C4, 0x3AB0A2, 0xCFF5A8, 0x8AD1F0 }, 0.15f },
    { "paper", { 0xF5EFE6, 0xF6C9A8, 0xE9A6B8, 0xFFE6B0, 0xC4CDF0 }, 0.8f },
};

static Style show_style(const Melt *m) {
    Style s = bare();
    // The recording's own shape inside a 16 by 9 canvas, eight hundredths of its height all round.
    float h = 0.84f, w = h * 3456 / 2234 / (16 / 9.0f);
    s.card = (blood_f32x4) { (1 - w) / 2, (1 - h) / 2, w, h };
    s.aspect = 16 / 9.0f;
    s.bg_kind = BG_MESH, s.bg_seed = m->seed;
    s.bg0 = rgb(m->rgb[0]), s.bg1 = rgb(m->rgb[1]), s.bg2 = rgb(m->rgb[2]), s.bg3 = rgb(m->rgb[3]), s.bg4 = rgb(m->rgb[4]);
    s.radius = 12 * h / 1117, s.cur_pt = 2 * h / 1117, s.shadow = 0.6f, s.motion_blur = 0.5f;
    s.ring = 1, s.ring_rgba = rgb(0xFFFFFF);
    s.cam_uv = (blood_f32x4) { 1, 0, 0, 1 }, s.cam_shadow = 0.6f, s.cam_squircle = 1;
    return s;
}

static void show_cam(Frame *f, float h, float round) {
    f->cam_h = h, f->cam_w = h / (16 / 9.0f), f->cam_x = 0.985f - f->cam_w / 2 - 0.012f, f->cam_y = 0.965f - h / 2, f->cam_r = round * h / 2, f->cam_alpha = 1;
}

// With ONLY set, just the pictures with that in their name.
static void shot_of(NSString *path, double t, uint32_t w, uint32_t h) {
    if (getenv("ONLY") && !strstr(path.lastPathComponent.UTF8String, getenv("ONLY"))) return;
    if (!write_still(t, w, h, path)) printf("%s\n", last_error().UTF8String);
    else printf("%s\n", path.UTF8String);
}

static void shot(NSString *path, double t) { shot_of(path, t, 3840, 2160); }

static void stills(NSString *out) {
    NSString *(^to)(NSString *) = ^(NSString *n) { return [out stringByAppendingPathComponent:n]; };
    Cut all = { 0, 2, 1 };
    show_take(in_folder(@"dark"), false);
    Style s = show_style(&melts[0]);
    lens_style(&s);
    lay(&all, 1, 60, 0, ^(Frame *f, uint32_t i) { f->cur_x = 0.46f, f->cur_y = 0.42f, f->cur_alpha = 1, f->shape = 9; show_cam(f, 0.24f, 0.55f); });
    shot(to(@"1-rest.png"), 0.5);

    lay(&all, 1, 60, 0, ^(Frame *f, uint32_t i) { f->zoom = 2.2f, f->cx = 0.42f, f->cy = 0.44f, f->cur_x = 0.41f, f->cur_y = 0.43f, f->cur_alpha = 1, f->cur_scale = 0.88f, f->shape = 9, f->ring_x = 0.41f, f->ring_y = 0.43f, f->ring_t = 0.35f; show_cam(f, 0.17f, 1); });
    s = show_style(&melts[1]);
    s.cam_border = 0.004f, s.cam_border_rgba = rgb(0xFFFFFF), s.cam_squircle = 0;
    lens_style(&s);
    shot(to(@"2-click.png"), 0.5);

    // Half way into a zoom, the pointer on its way.
    lay(&all, 1, 60, 0, ^(Frame *f, uint32_t i) { float a = i * 0.045f; f->zoom = 1 + a, f->cx = 0.5f - a * 0.12f, f->cy = 0.5f - a * 0.1f; f->cur_x = 0.2f + i * 0.02f, f->cur_y = 0.62f - i * 0.012f, f->cur_alpha = 1, f->shape = 9; show_cam(f, 0.24f - i * 0.002f, 0.55f); });
    s = show_style(&melts[0]);
    s.motion_blur = 1;
    lens_style(&s);
    shot(to(@"3-moving.png"), 10 / 60.0);
    lens_close();

    show_take(in_folder(@"light"), true);
    s = show_style(&melts[3]);
    lens_style(&s);
    lay(&all, 1, 60, 0, ^(Frame *f, uint32_t i) { f->cur_x = 0.46f, f->cur_y = 0.42f, f->cur_alpha = 1, f->shape = 9, f->ring_x = 0.46f, f->ring_y = 0.42f, f->ring_t = 0.3f; show_cam(f, 0.24f, 0.55f); });
    shot(to(@"4-light.png"), 0.5);
    s = show_style(&melts[2]);
    lens_style(&s);
    shot(to(@"5-mint.png"), 0.5);

    // A picture for a backdrop, sharp and blurred.
    NSString *wall = nil;
    for (NSString *f in [NSFileManager.defaultManager contentsOfDirectoryAtPath:@"/System/Library/Desktop Pictures" error:NULL]) if ([f.pathExtension isEqual:@"heic"]) wall = [@"/System/Library/Desktop Pictures" stringByAppendingPathComponent:f];
    lens_backdrop(bytes(wall), strlen(wall.UTF8String));
    s.bg_kind = BG_IMAGE;
    lens_style(&s);
    shot(to(@"6-image.png"), 0.5);
    s.bg_blur = 0.6f;
    lens_style(&s);
    shot(to(@"7-image-blurred.png"), 0.5);
    lens_close();
}

// What is drawn over the picture: things hidden and lit, captions and keys.
// Words and arrows over a recording that nobody made room in for them.
static void callouts_over(NSString *(^to)(NSString *), bool light, int near) {
    enum { WHITE = 0xFFFFFF, BLACK = 0x1D1D20, RED = 0xFF453A, YELLOW = 0xFFD60A, BLUE = 0x0A84FF };
    const char *tone = light ? "light" : "dark";
    for (int plate = 0; plate < 2; plate++) {
        Callout list[] = {
            { .a = 0, .b = 2, .x = 0.42f, .y = 0.3f, .size = 0.06f, .wide = 14, .rgb = WHITE, .kind = plate },
            { .a = 0, .b = 2, .x = 0.62f, .y = 0.55f, .size = 0.045f, .wide = 14, .rgb = RED, .kind = plate },
            { .a = 0, .b = 2, .x = 0.3f, .y = 0.72f, .size = 0.045f, .wide = 14, .rgb = YELLOW, .kind = plate },
            { .a = 0, .b = 2, .x = 0.75f, .y = 0.2f, .size = 0.05f, .wide = 12, .rgb = BLUE, .kind = plate },
            { .a = 0, .b = 2, .x = 0.55f, .y = 0.85f, .size = 0.05f, .wide = 14, .rgb = BLACK, .kind = plate },
            { .a = 0, .b = 2, .x = 0.6f, .y = 0.34f, .to_x = 0.44f, .to_y = 0.52f, .rgb = RED, .kind = CALL_ARROW },
            { .a = 0, .b = 2, .x = 0.1f, .y = 0.6f, .to_x = 0.24f, .to_y = 0.45f, .rgb = WHITE, .kind = CALL_ARROW },
            { .a = 0, .b = 2, .x = 0.8f, .y = 0.75f, .to_x = 0.8f, .to_y = 0.45f, .rgb = YELLOW, .kind = CALL_ARROW },
            { .a = 0, .b = 2, .x = 0.9f, .y = 0.3f, .to_x = 0.94f, .to_y = 0.32f, .rgb = BLUE, .kind = CALL_ARROW },
        };
        point_out(list, 9, @[ @"Press this 👋", @"It lands on the spot,\nat any frame rate", @"مرحبا بالعالم 2026", @"New", @"Donaudampfschiffahrtsgesellschaft, 漢字" ]);
        shot(to([NSString stringWithFormat:@"call-%s-%d-%s.png", tone, near, plate ? "plate" : "bare"]), 0.5);
    }
    lens_callouts(NULL, 0, NULL, 0);
}

static void over(NSString *out) {
    NSString *(^to)(NSString *) = ^(NSString *n) { return [out stringByAppendingPathComponent:n]; };
    Cut all = { 0, 2, 1 };
    for (int light = 0; light < 2; light++) {
        show_take(in_folder(light ? @"light" : @"dark"), light);
        Style s = show_style(&melts[light ? 3 : 0]);
        lens_style(&s);
        for (int near = 0; near < 2; near++) {
            lay(&all, 1, 60, 0, ^(Frame *f, uint32_t i) { f->zoom = near ? 2 : 1, f->cx = near ? 0.4f : 0.5f, f->cy = near ? 0.38f : 0.5f, f->cur_x = 0.46f, f->cur_y = 0.42f, f->cur_alpha = 1, f->shape = 9; show_cam(f, 0.24f, 0.55f); });
            Veil hide[] = { { 0, 2, 0.21f, 0.13f, 0.17f, 0.024f, 0 }, { 0, 2, 0.205f, 0.378f, 0.32f, 0.1f, 0 }, { 0, 2, 0.02f, 0.18f, 0.08f, 0.02f, 0 } };
            lens_veils(hide, 3);
            shot(to([NSString stringWithFormat:@"hide-%s-%d.png", light ? "light" : "dark", near]), 0.5);
            Veil lamp[] = { { 0, 2, 0.205f, 0.3f, 0.45f, 0.2f, 1 } };
            lens_veils(lamp, 1);
            shot(to([NSString stringWithFormat:@"lamp-%s-%d.png", light ? "light" : "dark", near]), 0.5);
            lens_veils(NULL, 0);
            Text both[] = { { .a = 0, .b = 2, .kind = 0 }, { .a = 0, .b = 2, .kind = 1 } };
            say(both, near ? @[ @"So that is the whole trick.", @"⌃⌥⇧⌘⎋" ] : @[ @"A spring lands where it was sent, at any frame rate, and that is what makes it feel right.", @"⇧⌘P" ]);
            shot(to([NSString stringWithFormat:@"text-%s-%d.png", light ? "light" : "dark", near]), 0.5);
            lens_labels(NULL, 0, NULL, 0, NULL, 0);
            callouts_over(to, light, near);
        }

        // Where there is less room: a tall video, and a large camera in one corner and in the other.
        Text both[] = { { .a = 0, .b = 2, .kind = 0 }, { .a = 0, .b = 2, .kind = 1 } };
        say(both, @[ @"A spring lands where it was sent, at any frame\nrate, and that is what makes it feel right.", @"⌘Z" ]);
        lay(&all, 1, 60, 0, ^(Frame *f, uint32_t i) { show_cam(f, 0.4f, 0.55f); if (light) f->cam_x = 1 - f->cam_x; });
        shot(to([NSString stringWithFormat:@"text-large-%d.png", light]), 0.5);
        s.aspect = 9 / 16.0f;
        s.card = (blood_f32x4) { 0.06f, 0.34f, 0.88f, 0.88f * 9 / 16 * 2234 / 3456 };
        lens_style(&s);
        lay(&all, 1, 60, 0, ^(Frame *f, uint32_t i) { f->cam_alpha = !light, f->cam_h = 0.2f, f->cam_w = 0.2f * 16 / 9, f->cam_x = 0.76f, f->cam_y = 0.86f, f->cam_r = 0.05f; });
        shot_of(to([NSString stringWithFormat:@"text-tall-%d.png", light]), 0.5, 1080, 1920);
        lens_labels(NULL, 0, NULL, 0, NULL, 0);
        lens_close();
    }
}

// Every look of the captions in every shape of video, over dark and light, with the camera and without.
static void lettered(NSString *out) {
    Cut all = { 0, 4, 1 };
    const struct { const char *name; float aspect; } shapes[] = { { "wide", 16 / 9.0f }, { "square", 1 }, { "tall", 9 / 16.0f } };
    const char *names[] = { "plate", "bold", "quiet" };
    const uint32_t colours[] = { 0xFFFFFF, 0xFFD60A };
    for (int light = 0; light < 2; light++) {
        show_take(in_folder(light ? @"light" : @"dark"), light);
        for (int shape = 0; shape < 3; shape++) {
            float aspect = shapes[shape].aspect;
            uint32_t w = lroundf(1080 * fmaxf(aspect, 1)), h = lroundf(1080 * fmaxf(1 / aspect, 1));
            Style s = show_style(&melts[light ? 3 : 0]);
            s.aspect = aspect;
            float high = 0.88f * aspect * 2234 / 3456;
            if (shape) s.card = (blood_f32x4) { 0.06f, (1 - high) / 2, 0.88f, high };
            lens_style(&s);
            for (int cam = 0; cam < 2; cam++) {
                float big = shape == 2 ? 0.2f : 0.3f;
                lay(&all, 1, 60, 0, ^(Frame *f, uint32_t i) { f->cam_alpha = cam, f->cam_h = big, f->cam_w = big / aspect, f->cam_x = 0.95f - big / aspect / 2, f->cam_y = 0.95f - big / 2, f->cam_r = 0.05f; });
                for (uint32_t look = 0; look < 3; look++) for (int colour = 0; colour < 2; colour++) {
                    bool tall = shape == 2;
                    lens_lettering(&(CaptionStyle) { look, colours[colour], (float[]) { 0.043f, 0.084f, 0.04f }[look], (float[]) { 24, 11, 26 }[look], tall ? 0.12f : 0.06f, tall ? 0.14f : 0.055f, tall ? 0.8f : 0.945f, 1 });
                    Text one = { .a = 0.5, .b = 4, .kind = 0 };
                    speak(&one, look == 1 ? @[ shape == 2 ? @"drag the edge\nof a clip" : @"drag the edge of" ] : @[ shape == 2 ? @"Then drag the edge of a clip\nto make it shorter." : @"Then drag the edge of a clip to\nmake it shorter, and press play." ], 0.3);
                    shot_of([out stringByAppendingPathComponent:[NSString stringWithFormat:@"%s-%s-%s-%s-%s.png", names[look], shapes[shape].name, light ? "light" : "dark", cam ? "camera" : "alone", colour ? "yellow" : "white"]], 1.25, w, h);
                }
            }
        }
        lens_close();
    }
}

static void sort(double *v, int n) {
    qsort_b(v, n, sizeof *v, ^int(const void *a, const void *b) { return (*(double *)a > *(double *)b) - (*(double *)a < *(double *)b); });
}

// Ten seconds of film each time, the formats in turn, so that whatever else the Mac does falls on all.
static void export_speed(void) {
    enum { SECONDS = 10, RUNS = 5 };
    const struct { const char *name; Export e; } formats[] = {
        { "HEVC 4K60", { 3840, 2160, 60, HEVC, 0.6f } }, { "H.264 4K60", { 3840, 2160, 60, H264, 0.6f } }, { "ProRes 4K60", { 3840, 2160, 60, PRORES, 1 } },
        { "HEVC 1080p60", { 1920, 1080, 60, HEVC, 0.6f } }, { "GIF 960x540", { 960, 540, 25, GIF, 0.6f } },
    };
    enum { FORMATS = sizeof formats / sizeof *formats };
    double times[FORMATS][RUNS], rate[FORMATS];
    for (int run = 0; run < RUNS; run++) for (int i = 0; i < FORMATS; i++) {
        if (getenv("ONLY") && !strstr(getenv("ONLY"), formats[i].name)) continue;
        Job j;
        double t0 = clock_now();
        export_to(in_folder(formats[i].e.codec == GIF ? @"b.gif" : formats[i].e.codec == PRORES ? @"b.mov" : @"b.mp4"), formats[i].e, &j);
        times[i][run] = clock_now() - t0;
        rate[i] = j.phase == DONE ? j.bytes * 8 / 1e6 / SECONDS : NAN;
    }
    for (int i = 0; i < FORMATS; i++) {
        if (getenv("ONLY") && !strstr(getenv("ONLY"), formats[i].name)) continue;
        sort(times[i], RUNS);
        printf("%s: %.1fx real time (median of %d, %.1fx to %.1fx), %.0f frames a second, %.1f Mbit/s\n", formats[i].name, SECONDS / times[i][RUNS / 2], RUNS,
               SECONDS / times[i][RUNS - 1], SECONDS / times[i][0], SECONDS * formats[i].e.fps / times[i][RUNS / 2], rate[i]);
    }
}

// Different pictures of the film a second in a window of 2560x1440, at each speed.
static void speeds(void) {
    lay(&(Cut) { 0, 10, 1 }, 1, 60, 0, NULL);
    const float rates[] = { 1, 2, 4, 8, -1, -2, -4, -8 };
    for (int i = 0; i < 8; i++) {
        lens_seek(rates[i] > 0 ? 0.2 : 9.8);
        spin(0.5, ^bool { lens_preview(2560, 1440); return false; });
        lens_play(rates[i]);
        __block int shown = 0;
        __block double last = clock_now(), gap = 0, call = 0;
        __block uint64_t before = 0;
        double t0 = last;
        spin(fmin(3, 9 / fabs(rates[i])), ^bool {
            double a = clock_now();
            uint64_t b = lens_preview(2560, 1440);
            call = fmax(call, clock_now() - a);
            if (!b) return false;
            // Text runs through these rows, a few pixels further in each picture.
            CVPixelBufferRef p = (CVPixelBufferRef)b;
            CVPixelBufferLockBaseAddress(p, kCVPixelBufferLock_ReadOnly);
            const uint64_t *row = CVPixelBufferGetBaseAddress(p);
            uint64_t sum = 0;
            for (size_t i = CVPixelBufferGetBytesPerRow(p) / 8 * 700, n = i + CVPixelBufferGetBytesPerRow(p) / 8 * 16; i < n; i++) sum = sum * 31 + row[i];
            CVPixelBufferUnlockBaseAddress(p, kCVPixelBufferLock_ReadOnly);
            if (sum != before) gap = fmax(gap, a - last), last = a, shown++;
            before = sum;
            return false;
        });
        printf("at %gx: %.1f pictures a second, longest gap %.0f ms, slowest call %.1f ms\n", rates[i], shown / (clock_now() - t0), gap * 1000, call * 1000);
        lens_play(0);
    }
}

// Ten busy seconds in 4K with a camera, made once for each folder.
static void open_busy(NSString *where) {
    take_folder = where;
    enum { SECONDS = 10 };
    if (![NSFileManager.defaultManager fileExistsAtPath:in_take(@"screen.mov")]) {
        Pixels screen = editor(3840, 2160, false), cam = person();
        // Text that scrolls and a block that runs, so that every frame has work in it.
        write_film(@"screen.mov", screen, SECONDS * 60, 60, true, 60, ^(Pixels p, int i) {
            for (int y = 300; y < 1500; y++) memcpy(p.at + ((size_t)y * p.w + 2000) * 4, screen.at + ((size_t)(300 + (y + i * 6) % 1500) * p.w + 500) * 4, 1700 * 4);
        });
        write_film(@"camera.mov", cam, SECONDS * 30, 30, false, 16, ^(Pixels p, int i) { write_number(p, i, 100 + i % 200, 900, 40); });
        free(screen.at);
        free(cam.at);
    }
    lens_open(bytes(where), strlen(where.UTF8String), 2, 0, true, true);
    wait_ready();
}

// What captions cost, in turns, so that whatever else the Mac does falls on all: none, ones that stand still, and
// ones that light up word by word.
static void caption_cost(NSString *where) {
    enum { SECONDS = 10, RUNS = 5, EXPORTED = 2 };
    open_busy(where);
    Style s = show_style(&melts[0]);
    lens_style(&s);
    lens_lettering(&(CaptionStyle) { 0, 0xFFD60A, 0.043f, 24, 0.06f, 0.055f, 0.945f, 1 });
    const char *names[] = { "no captions", "still captions", "lit captions" };
    double sent[3][RUNS], cpu[3][RUNS], shown[3] = { 0 }, redraw[3][RUNS * 20];
    for (int run = 0; run < RUNS; run++) for (int k = 0; k < 3; k++) {
        Text list[SECONDS / 2];
        NSMutableArray *words = [NSMutableArray array];
        for (int i = 0; i < SECONDS / 2; i++) {
            list[i] = (Text) { .a = i * 2, .b = i * 2 + 1.9, .kind = 0 };
            [words addObject:[NSString stringWithFormat:@"Then drag the edge of clip %d to\nmake it shorter, and press play.", i]];
        }
        if (k) speak(list, words, k == 2 ? 0.13 : 0); else lens_labels(NULL, 0, NULL, 0, NULL, 0);

        Cut all = { 0, SECONDS, 1 };
        lay(&all, 1, 60, 0, ^(Frame *f, uint32_t i) { show_cam(f, 0.24f, 0.55f); });
        lens_seek(1);
        spin(0.4, ^bool { lens_preview(2560, 1440); return false; });
        for (int i = 0; i < 20; i++) {
            s.radius = 0.01f + (i + 1) * 0.0005f;
            lens_style(&s);
            double t0 = clock_now();
            while (!lens_preview(2560, 1440) && clock_now() - t0 < 1) usleep(50);
            redraw[k][run * 20 + i] = 1000 * (clock_now() - t0);
        }
        struct rusage before, after;
        __block int seen = 0;
        lens_play(true);
        spin(0.3, ^bool { lens_preview(2560, 1440); return false; });
        getrusage(RUSAGE_SELF, &before);
        spin(1.5, ^bool { seen += lens_preview(2560, 1440) != 0; return false; });
        getrusage(RUSAGE_SELF, &after);
        lens_play(false);
        cpu[k][run] = 100 / 1.5 * (after.ru_utime.tv_sec - before.ru_utime.tv_sec + after.ru_stime.tv_sec - before.ru_stime.tv_sec + (after.ru_utime.tv_usec - before.ru_utime.tv_usec + after.ru_stime.tv_usec - before.ru_stime.tv_usec) / 1e6);
        shown[k] += seen / 1.5 / RUNS;

        Cut part = { 0, EXPORTED, 1 };
        lay(&part, 1, 60, 0, ^(Frame *f, uint32_t i) { show_cam(f, 0.24f, 0.55f); });
        Job j;
        double t0 = clock_now();
        export_to(in_folder(@"cost.mp4"), (Export) { 3840, 2160, 60, HEVC, 0.6f }, &j);
        sent[k][run] = EXPORTED * 60 / (clock_now() - t0);
    }
    for (int k = 0; k < 3; k++) {
        sort(sent[k], RUNS), sort(cpu[k], RUNS), sort(redraw[k], RUNS * 20);
        printf("%-15s export in 4K %.0f frames a second (%.0f to %.0f), playing at 2560x1440 %.1f pictures a second with %.0f%% of a core (%.0f to %.0f), a change drawn in %.2f ms\n",
               names[k], sent[k][RUNS / 2], sent[k][0], sent[k][RUNS - 1], shown[k], cpu[k][RUNS / 2], cpu[k][0], cpu[k][RUNS - 1], redraw[k][RUNS * 10]);
    }
    lens_close();
}

static void bench(NSString *where) {
    enum { SECONDS = 10 };
    open_busy(where);
    Style s = show_style(&melts[0]);
    lens_style(&s);
    Cut all = { 0, SECONDS, 1 };
    // Zooms in and out all the time, which is the dearest thing to draw.
    void (^busy)(Frame *, uint32_t) = ^(Frame *f, uint32_t i) {
        float a = 0.5f - 0.5f * cosf(i * 0.035f);
        f->zoom = 1 + 1.2f * a, f->cx = 0.5f - 0.18f * a, f->cy = 0.5f - 0.1f * a;
        f->cur_x = 0.4f + 0.25f * sinf(i * 0.05f), f->cur_y = 0.45f + 0.2f * cosf(i * 0.06f), f->cur_alpha = 1, f->shape = 9;
        show_cam(f, 0.24f, 0.55f);
    };
    lay(&all, 1, 60, 0, busy);
    if (getenv("ONLY")) return strcmp(getenv("ONLY"), "speeds") ? export_speed() : speeds();

    double took[64];
    int n = 0;
    for (int i = 0; i < 40; i++) {
        lens_seek(fmod(i * 7.3, SECONDS - 0.1));
        double t0 = clock_now();
        while (!lens_preview(2560, 1440) && clock_now() - t0 < 3) usleep(300);
        took[n++] = 1000 * (clock_now() - t0);
        spin(0.02, NULL);
    }
    sort(took, n);
    printf("far seek to picture, 2560x1440: median %.0f ms, worst %.0f ms\n", took[n / 2], took[n - 1]);

    // The last seek may have shown a close picture and still be decoding the right one.
    for (double until = clock_now() + 0.5; clock_now() < until; usleep(1000)) lens_preview(2560, 1440);
    n = 0;
    for (int i = 0; i < 40; i++) {
        s.radius = 0.01f + i * 0.0005f;
        lens_style(&s);
        double t0 = clock_now();
        while (!lens_preview(2560, 1440) && clock_now() - t0 < 1) usleep(100);
        took[n++] = 1000 * (clock_now() - t0);
    }
    sort(took, n);
    printf("slider to picture, 2560x1440: median %.1f ms, worst %.1f ms\n", took[n / 2], took[n - 1]);

    for (int exporting = 0; exporting < 2; exporting++) {
        NSString *path = in_folder(@"behind.mp4");
        Export e = { 3840, 2160, 60, HEVC, 0.6f };
        if (exporting) begin_export(&e, path);
        lens_seek(1);
        spin(0.3, NULL);
        lens_play(true);
        __block int shown = 0;
        __block double last = 0, gap = 0, call = 0;
        struct rusage before, after;
        getrusage(RUSAGE_SELF, &before);
        spin(4, ^bool {
            double t0 = clock_now();
            uint64_t b = lens_preview(2560, 1440);
            call = fmax(call, clock_now() - t0);
            if (b) { if (last) gap = fmax(gap, t0 - last); last = t0; shown++; }
            return false;
        });
        getrusage(RUSAGE_SELF, &after);
        double cpu = after.ru_utime.tv_sec - before.ru_utime.tv_sec + after.ru_stime.tv_sec - before.ru_stime.tv_sec + (after.ru_utime.tv_usec - before.ru_utime.tv_usec + after.ru_stime.tv_usec - before.ru_stime.tv_usec) / 1e6;
        lens_play(false);
        printf("playing 4 s at 2560x1440%s: %.1f pictures a second, longest gap %.0f ms, slowest call %.1f ms, CPU %.0f%% of a core\n", exporting ? " during a 4K export" : "", shown / 4.0, gap * 1000, call * 1000, cpu * 25);
        lens_export_cancel();
        spin(5, ^bool { Job j; lens_job(&j); return j.phase == IDLE; });
    }

    speeds();
    export_speed();
    lens_close();
}

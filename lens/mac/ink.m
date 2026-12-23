// What is drawn over the picture: covers, captions and pressed keys.
#import "compose.h"
#import <CoreText/CoreText.h>

enum { VEIL_HIDE, VEIL_LIGHT, VEIL_LOUPE };
enum { TEXT_CAPTION, TEXT_KEYS };

// Seconds of the video.
static const double VEIL_FADE = 0.2;
static const double LOUPE_GROW = 0.45;

static float eased(double x) {
    x = fmin(fmax(x, 0), 1);
    return (float)(x * x * (3 - 2 * x));
}

id<MTLBuffer> lay_covers(Plan *plan, Film *film, double src, double speed, Shot *shot, Still *screen, id<MTLCommandBuffer> work, id<MTLBuffer> *weave) {
    const Veil *veils = plan->veils.bytes;
    size_t n = plan->veils.length / sizeof *veils;
    if (n == 0) return nil;
    NSMutableData *kinds[2] = { NSMutableData.new, NSMutableData.new };
    simd_float2 card = shot->card.zw;
    float brightest = 0;
    // A picture that stands in for one that will not decode, or is not there yet, brings its own covers. They
    // count for as long as it was on the screen.
    double from = INFINITY, to = -INFINITY;
    if ([film at:src] != screen->at) {
        from = film->samples[film->order[screen->at]].pts;
        to = screen->at + 1 < film->count ? film->samples[film->order[screen->at + 1]].pts : film->duration;
    }
    for (size_t i = 0; i < n; i++) {
        const Veil *v = &veils[i];
        if (v->kind == VEIL_LOUPE) continue;
        // Only outside of its span does it fade, so that its first and last picture are whole.
        float alpha = eased(1 - fmax(v->a - src, src - v->b) / (VEIL_FADE * speed));
        if (v->kind == VEIL_HIDE && v->a < to && v->b >= from) alpha = 1;
        if (alpha == 0) continue;
        simd_float2 reach = simd_make_float2(v->w, v->h) * card, middle = (simd_make_float2(v->x, v->y) * 2 + simd_make_float2(v->w, v->h) - 1) * card;
        float shorter = fminf(reach.x, reach.y), radius = fminf(0.024f * card.y, 0.5f * shorter);
        if (v->kind == VEIL_HIDE) {
            // Large enough that the corners of what was asked for are under the round ones, and that no
            // filter reaches from beside it to what is under it.
            float texel = 2 * card.y / (shot->screen.part.w - shot->screen.part.y);
            reach += 0.3f * radius + 2 * fmaxf(1, texel) / fminf(1, shot->now.zoom);
        }
        Box b = { .at = simd_make_float4(middle, reach), .radius = radius, .alpha = alpha };
        [kinds[v->kind] appendBytes:&b length:sizeof b];
        if (v->kind == VEIL_LIGHT) brightest = fmaxf(brightest, alpha);
    }
    shot->hidden = (unsigned)(kinds[VEIL_HIDE].length / sizeof(Box));
    shot->lit = (unsigned)(kinds[VEIL_LIGHT].length / sizeof(Box));
    if (shot->hidden + shot->lit == 0) return nil;

    // One that comes while another one shines does not take light from it.
    Box *lamps = kinds[VEIL_LIGHT].mutableBytes;
    for (unsigned i = 0; i < shot->lit; i++) lamps[i].alpha /= brightest;
    shot->dark = 0.42f * brightest;
    [kinds[VEIL_HIDE] appendData:kinds[VEIL_LIGHT]];
    id<MTLBuffer> boxes = [gpu() newBufferWithBytes:kinds[VEIL_HIDE].bytes length:kinds[VEIL_HIDE].length options:MTLResourceStorageModeShared];
    if (shot->hidden == 0) return boxes;

    Loom loom = { .screen = shot->screen, .card = card, .hidden = shot->hidden };
    *weave = [gpu() newBufferWithLength:shot->hidden * WEAVE * WEAVE * sizeof(simd_float4) options:MTLResourceStorageModePrivate];
    id<MTLComputeCommandEncoder> c = [work computeCommandEncoder];
    [c setComputePipelineState:kernel_state(@"weave")];
    [c setBytes:&loom length:sizeof loom atIndex:0];
    [c setBuffer:boxes offset:0 atIndex:1];
    [c setBuffer:*weave offset:0 atIndex:2];
    [c setTexture:screen->plane[0] atIndex:0];
    [c setTexture:screen->plane[1] atIndex:1];
    [c dispatchThreads:MTLSizeMake(WEAVE * WEAVE, shot->hidden, 1) threadsPerThreadgroup:MTLSizeMake(WEAVE * WEAVE, 1, 1)];
    [c endEncoding];
    return boxes;
}

// How large a loupe is at `src`, 0..1. It leaves quickly and lands gently, both ways.
static float grown(const Veil *v, double src, double speed) {
    const double pace = 8, whole = 1 - (1 + pace) * exp(-pace);
    bool after = src > v->b;
    double x = after ? src - v->b : src - v->a + LOUPE_GROW * speed;
    x = pace * fmin(fmax(x / (LOUPE_GROW * speed), 0), 1);
    double way = (1 - (1 + x) * exp(-x)) / whole;
    return after ? 1 - way : way;
}

// Where the loupe is when `view` shows the canvas, and what it shows. Returns how much it enlarges.
static float hold(const Veil *v, const Shot *shot, Pose view, float size, simd_float4 *at, simd_float2 *center, float *zoom) {
    simd_float2 half = shot->size / 2, card = shot->card.zw;
    simd_float2 middle = shot->card.xy + (simd_make_float2(v->x, v->y) * 2 + simd_make_float2(v->w, v->h) - 1) * card;
    simd_float2 box = simd_make_float2(v->w, v->h) * card * view.zoom, room = half - 0.02f * shot->size.y;
    float times = powf(fmaxf(1, fminf(2, simd_reduce_min(room / box))), size);
    // It stays on the canvas, but always over what it shows.
    simd_float2 there = (middle - view.center) * view.zoom, spare = box * (times - 1);
    simd_float2 put = simd_clamp(there, box * times - room, room - box * times);
    put = simd_clamp(put, there - spare, there + spare);
    *at = simd_make_float4(half + put, box * times);
    *zoom = view.zoom * times;
    *center = middle - put / *zoom;
    return times;
}

id<MTLBuffer> lay_loupes(Plan *plan, double was, double src, double speed, Shot *shot) {
    const Veil *veils = plan->veils.bytes;
    size_t n = plan->veils.length / sizeof *veils;
    NSMutableData *all = [NSMutableData data];
    for (size_t i = 0; i < n; i++) {
        const Veil *v = &veils[i];
        if (v->kind != VEIL_LOUPE) continue;
        float now = grown(v, src, speed), then = simd_mix(now, grown(v, was, speed), plan->style.motion_blur);
        if (now == 0) continue;
        Loupe l;
        hold(v, shot, shot->was, then, &l.was_at, &l.was_center, &l.was_zoom);
        float times = hold(v, shot, shot->now, now, &l.now_at, &l.now_center, &l.now_zoom);
        l.rim = now * simd_smoothstep(1, 1.3f, times);
        l.radius = l.rim * fminf(0.022f * shot->size.y, 0.5f * fminf(l.now_at.z, l.now_at.w));
        [all appendBytes:&l length:sizeof l];
    }
    shot->loupes = (unsigned)(all.length / sizeof(Loupe));
    return shot->loupes ? [gpu() newBufferWithBytes:all.bytes length:all.length options:MTLResourceStorageModeShared] : nil;
}

// Seconds of the video that a text takes to come or go.
static const double TEXT_FADE = 0.15;
// Two texts closer than this change into each other, with the first one waiting for the second.
static const double TEXT_GAP = 0.3;

// The text of `kind` at frame `i`, or -1.
static long text_at(Plan *plan, unsigned kind, long i) {
    const Text *all = plan->labels.bytes;
    if (i < 0 || i >= plan.count) return -1;
    double src = ((const Frame *)plan->frames.bytes)[i].src;
    long lo = 0, hi = plan->labels.length / sizeof *all;
    while (lo < hi) {
        long mid = (lo + hi) / 2;
        if (all[mid].a <= src) lo = mid + 1; else hi = mid;
    }
    while (--lo >= 0) if (all[lo].kind == kind) return src < all[lo].b ? lo : -1;
    return -1;
}

// The same, with short gaps between two texts closed.
static long text_held(Plan *plan, unsigned kind, long i) {
    long now = text_at(plan, kind, i), gap = lround(TEXT_GAP * plan->fps);
    if (now >= 0) return now;
    for (long back = 1; back < gap; back++) {
        long before = text_at(plan, kind, i - back);
        if (before < 0) continue;
        for (long on = 1; on <= gap - back; on++) if (text_at(plan, kind, i + on) >= 0) return before;
        return -1;
    }
    return -1;
}

// A text laid out for one size of the video.
@interface Sign : NSObject {
@public
    id<MTLTexture> picture;
    double room;             // Pixels around it for its shadow.
}
@end
@implementation Sign
@end

// `paint` gets a context with (0, 0) at the bottom left of what lies inside of `room`.
static Sign *sign_of(double w, double h, double room, void (^paint)(CGContextRef)) {
    size_t tw = ceil(w + 2 * room), th = ceil(h + 2 * room);
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef c = CGBitmapContextCreate(NULL, tw, th, 8, tw * 4, space, (uint32_t)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);
    CGContextSetShouldSmoothFonts(c, false);
    CGContextTranslateCTM(c, room, room);
    paint(c);
    Sign *s = [Sign new];
    MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:tw height:th mipmapped:NO];
    s->picture = [gpu() newTextureWithDescriptor:d];
    [s->picture replaceRegion:MTLRegionMake2D(0, 0, tw, th) mipmapLevel:0 withBytes:CGBitmapContextGetData(c) bytesPerRow:tw * 4];
    s->room = room;
    CGContextRelease(c);
    return s;
}

static void rounded(CGContextRef c, CGRect r, double radius) {
    CGPathRef path = CGPathCreateWithRoundedRect(r, radius, radius, NULL);
    CGContextAddPath(c, path);
    CGPathRelease(path);
}

static NSAttributedString *styled(NSString *s, double size, NSFontWeight weight) {
    // The system sets large letters close together, which is harder to read on a phone.
    return [[NSAttributedString alloc] initWithString:s attributes:@{ NSFontAttributeName: [NSFont systemFontOfSize:size weight:weight], NSKernAttributeName: @(0.004 * size), (id)kCTForegroundColorFromContextAttributeName: @YES }];
}

static double width_of(id line) {
    return CTLineGetTypographicBounds((CTLineRef)line, NULL, NULL, NULL) - CTLineGetTrailingWhitespaceWidth((CTLineRef)line);
}

// `words` on at most two lines no wider than `wide`, or nil. With `cut` it ends in an ellipsis rather
// than not to fit.
static NSArray *lines_of(NSString *words, double size, double wide, bool cut) {
    NSMutableArray *asked = [NSMutableArray array];
    double widest = 0;
    for (NSString *part in [words componentsSeparatedByString:@"\n"]) {
        [asked addObject:CFBridgingRelease(CTLineCreateWithAttributedString((CFAttributedStringRef)styled(part, size, NSFontWeightSemibold)))];
        widest = fmax(widest, width_of(asked.lastObject));
    }
    if (asked.count <= 2 && widest <= wide) return asked;

    NSAttributedString *all = styled([words stringByReplacingOccurrencesOfString:@"\n" withString:@" "], size, NSFontWeightSemibold);
    CTTypesetterRef setter = CTTypesetterCreateWithAttributedString((CFAttributedStringRef)all);
    long n = all.length, first = CTTypesetterSuggestLineBreak(setter, 0, wide);
    NSArray *lines = nil;
    if (first + CTTypesetterSuggestLineBreak(setter, first, wide) >= n) {
        // The narrowest that still takes two lines makes them about as long as each other.
        double lo = wide / 2, hi = wide;
        while (hi - lo > 1) {
            double mid = (lo + hi) / 2;
            long one = CTTypesetterSuggestLineBreak(setter, 0, mid);
            if (one + CTTypesetterSuggestLineBreak(setter, one, mid) >= n) hi = mid; else lo = mid;
        }
        first = CTTypesetterSuggestLineBreak(setter, 0, hi);
        lines = @[ CFBridgingRelease(CTTypesetterCreateLine(setter, CFRangeMake(0, first))), CFBridgingRelease(CTTypesetterCreateLine(setter, CFRangeMake(first, n - first))) ];
    } else if (cut) {
        id rest = CFBridgingRelease(CTTypesetterCreateLine(setter, CFRangeMake(first, n - first)));
        id dots = CFBridgingRelease(CTLineCreateWithAttributedString((CFAttributedStringRef)styled(@"…", size, NSFontWeightSemibold)));
        lines = @[ CFBridgingRelease(CTTypesetterCreateLine(setter, CFRangeMake(0, first))), CFBridgingRelease(CTLineCreateTruncatedLine((CTLineRef)rest, wide, kCTLineTruncationEnd, (CTLineRef)dots)) ];
    }
    CFRelease(setter);
    return lines;
}

static Sign *caption(NSString *words, double size, double wide) {
    double full = size;
    NSArray *lines;
    while (!(lines = lines_of(words, size, wide, size < 0.72 * full))) size *= 0.92;
    double widest = 0, step = round(1.22 * size), side = 0.56 * size, above = 0.3 * size;
    for (id l in lines) widest = fmax(widest, width_of(l));
    double w = ceil(widest + 2 * side), h = ceil(lines.count * step + 2 * above);
    return sign_of(w, h, 0, ^(CGContextRef c) {
        // So dense that the words under it do not mix with these. The rim is for dark pictures.
        double hair = fmax(1, 0.022 * full);
        rounded(c, CGRectMake(0, 0, w, h), 0.42 * full);
        CGContextSetRGBFillColor(c, 0.06, 0.06, 0.075, 0.9);
        CGContextFillPath(c);
        rounded(c, CGRectMake(hair / 2, hair / 2, w - hair, h - hair), 0.42 * full - hair / 2);
        CGContextSetRGBStrokeColor(c, 1, 1, 1, 0.09);
        CGContextSetLineWidth(c, hair);
        CGContextStrokePath(c);
        CGContextSetRGBFillColor(c, 1, 1, 1, 1);
        for (NSUInteger i = 0; i < lines.count; i++) {
            // Half the height of a capital above and below the middle of its line.
            CGContextSetTextPosition(c, (w - width_of(lines[i])) / 2, round(h - above - (i + 0.5) * step - 0.352 * size));
            CTLineDraw((CTLineRef)lines[i], c);
        }
    });
}

static Sign *keys(NSString *text, double h) {
    // As a Mac keyboard has them.
    NSDictionary *names = @{ @"⎋": @"esc", @"⇥": @"tab", @"⏎": @"return", @"⌫": @"delete", @"␣": @"space" };
    NSMutableArray *faces = [NSMutableArray array], *sizes = [NSMutableArray array], *signs = [NSMutableArray array];
    [text enumerateSubstringsInRange:NSMakeRange(0, text.length) options:NSStringEnumerationByComposedCharacterSequences usingBlock:^(NSString *key, NSRange r, NSRange around, BOOL *stop) {
        NSString *name = names[key];
        double size = name ? 0.36 * h : 0.5 * h;
        [faces addObject:CFBridgingRelease(CTLineCreateWithAttributedString((CFAttributedStringRef)styled(name ?: key, size, NSFontWeightMedium)))];
        [sizes addObject:@(size)];
        [signs addObject:@(!name && [key characterAtIndex:0] >= 0x2190)];
    }];
    double gap = round(0.13 * h), lip = round(0.055 * h), w = -gap;
    NSMutableArray *widths = [NSMutableArray array];
    for (id f in faces) {
        [widths addObject:@(round(fmax(1.08 * h, width_of(f) + 0.44 * h)))];
        w += [widths.lastObject doubleValue] + gap;
    }
    return sign_of(w, h, ceil(0.34 * h), ^(CGContextRef c) {
        double x = 0, radius = 0.23 * h, hair = fmax(1, 0.018 * h);
        for (NSUInteger i = 0; i < faces.count; i++) {
            CGRect whole = CGRectMake(x, 0, [widths[i] doubleValue], h), top = CGRectMake(x, lip, whole.size.width, h - lip);
            CGContextSaveGState(c);
            CGColorRef dark = CGColorCreateSRGB(0, 0, 0, 0.45);
            CGContextSetShadowWithColor(c, CGSizeMake(0, -0.07 * h), 0.24 * h, dark);
            CGColorRelease(dark);
            rounded(c, whole, radius);
            CGContextSetRGBFillColor(c, 0.045, 0.045, 0.055, 1);
            CGContextFillPath(c);
            CGContextRestoreGState(c);

            CGContextSaveGState(c);
            rounded(c, top, radius);
            CGContextClip(c);
            CGGradientRef g = CGGradientCreateWithColorComponents(CGBitmapContextGetColorSpace(c), (CGFloat[]) { 0.27, 0.275, 0.305, 1, 0.165, 0.17, 0.19, 1 }, NULL, 2);
            CGContextDrawLinearGradient(c, g, CGPointMake(0, h), CGPointMake(0, lip), 0);
            CGGradientRelease(g);
            CGContextRestoreGState(c);
            rounded(c, CGRectInset(top, hair / 2, hair / 2), radius - hair / 2);
            CGContextSetRGBStrokeColor(c, 1, 1, 1, 0.17);
            CGContextSetLineWidth(c, hair);
            CGContextStrokePath(c);

            CGContextSetRGBFillColor(c, 1, 1, 1, 0.96);
            // Letters stand on their line, signs like ⌃ sit in the middle.
            CGRect ink = CTLineGetBoundsWithOptions((CTLineRef)faces[i], kCTLineBoundsUseGlyphPathBounds);
            double middle = [signs[i] boolValue] ? CGRectGetMidY(ink) : 0.352 * [sizes[i] doubleValue];
            CGContextSetTextPosition(c, CGRectGetMidX(whole) - CGRectGetMidX(ink), lip + (h - lip) / 2 - middle);
            CTLineDraw((CTLineRef)faces[i], c);
            x += whole.size.width + gap;
        }
    });
}

// Where the camera is while text `k` shows, as left, top, right and bottom in pixels.
static simd_float4 camera_during(Plan *plan, unsigned kind, long k, long i, simd_float2 size) {
    const Frame *f = plan->frames.bytes;
    simd_float4 all = { INFINITY, INFINITY, -INFINITY, -INFINITY };
    for (int way = -1; way <= 1; way += 2) for (long j = i; j >= 0 && j < plan.count && text_held(plan, kind, j) == k; j += way) {
        if (f[j].cam_alpha <= 0) continue;
        simd_float2 mid = simd_make_float2(f[j].cam_x, f[j].cam_y) * size, reach = simd_make_float2(f[j].cam_w, f[j].cam_h) * size / 2;
        all.xy = simd_min(all.xy, mid - reach);
        all.zw = simd_max(all.zw, mid + reach);
    }
    return all;
}

typedef struct {
    double middle;
    double wide;
    double floor;
} Room;

// Room for text at the bottom of the video that is at best `want` and at least `need` pixels wide. It
// follows from where the camera is and not from the text, so that texts that follow each other do not
// jump about.
static Room room_for(simd_float4 cam, simd_float2 size, double want, double need) {
    double unit = fmin(size.x, size.y), apart = 0.02 * unit, edge = 0.04 * size.x;
    Room r = { size.x / 2, want, size.y - 0.055 * unit };
    bool below = cam.w < size.y - 0.22 * unit;
    if (cam.z < cam.x || below || (cam.x > r.middle + want / 2 || cam.z < r.middle - want / 2)) return r;
    double left = cam.x - apart, right = cam.z + apart, half = fmax(left - r.middle, r.middle - right);
    if (2 * half >= need) return (Room) { r.middle, fmin(want, 2 * half), r.floor };
    double from = left - edge > size.x - edge - right ? edge : right, to = from == edge ? left : size.x - edge;
    if (to - from >= need) return (Room) { (from + to) / 2, fmin(want, to - from), r.floor };
    // A camera as wide as the screen next to it is read over, like any picture.
    if (cam.y > size.y / 2 && cam.z - cam.x < 0.6 * size.x) r.floor = cam.y - apart;
    return r;
}

@implementation Ink {
    NSCache<NSString *, Sign *> *signs;
}

- (instancetype)init {
    self = [super init];
    signs = [NSCache new];
    signs.countLimit = 8;
    return self;
}

+ (void)warmUp {
    caption(@"A", 40, 400);
    keys(@"⌘A", 40);
}

- (Sign *)sign:(NSString *)key made:(Sign *(^)(void))make {
    Sign *s = [signs objectForKey:key];
    if (!s) [signs setObject:s = make() forKey:key];
    return s;
}

- (void)draw:(Plan *)plan frame:(long)i size:(simd_float2)size on:(id<MTLRenderCommandEncoder>)e {
    const Text *all = plan->labels.bytes;
    double unit = fmin(size.x, size.y), ceiling = 0, covered = 0;
    for (unsigned kind = TEXT_CAPTION; kind <= TEXT_KEYS; kind++) {
        // How much of the last moments each of the two latest texts was there.
        long n = MAX(1, lround(TEXT_FADE * plan->fps)), shown[2] = { -1, -1 };
        double part[2] = { 0, 0 };
        for (long j = i - n + 1; j <= i; j++) {
            long k = text_held(plan, kind, j);
            if (k < 0) continue;
            if (k != shown[1]) shown[0] = shown[1], part[0] = part[1], shown[1] = k, part[1] = 0;
            part[1] += 1.0 / n;
        }
        if (shown[1] < 0) continue;
        float there = eased(part[0] + part[1]);
        Sheet sheet = { .alpha = there, .later = (float)(part[1] / (part[0] + part[1])) };
        double top = 0, x0 = size.x, y0 = size.y, x1 = 0, y1 = 0;
        id<MTLTexture> pictures[2];
        for (int l = 0; l < 2; l++) {
            long k = shown[l] < 0 ? shown[1] : shown[l];
            NSString *words = [[NSString alloc] initWithBytes:(const char *)plan->words.bytes + all[k].from length:all[k].len encoding:NSUTF8StringEncoding];
            // While it goes, the frames it was on are behind.
            long on = i;
            while (text_held(plan, kind, on) != k) on--;
            double em = 0.043 * unit, h = round(0.078 * unit);
            Room room = room_for(camera_during(plan, kind, k, on, size), size, fmin(24 * em, 0.88 * size.x), 14 * em);
            Sign *s;
            if (kind == TEXT_CAPTION) {
                int wide = floor(room.wide / em * 4);
                s = [self sign:[NSString stringWithFormat:@"%d %g %@", wide, em, words] made:^{ return caption(words, em, (wide / 4.0 - 1.12) * em); }];
            } else {
                s = [self sign:[NSString stringWithFormat:@"keys %g %@", h, words] made:^{ return keys(words, h); }];
                room.floor += (fmin(ceiling - 0.022 * unit, room.floor) - room.floor) * covered;
            }
            pictures[l] = s->picture;
            double x = round(room.middle - s->picture.width / 2.0), y = round(room.floor + s->room - s->picture.height + (1 - there) * 0.014 * unit);
            sheet.at[l] = simd_make_int2(x, y);
            top += (l ? sheet.later : 1 - sheet.later) * (y + s->room);
            x0 = fmin(x0, x), y0 = fmin(y0, y), x1 = fmax(x1, x + s->picture.width), y1 = fmax(y1, y + s->picture.height);
        }
        ceiling = top, covered = there;
        x0 = fmax(x0, 0), y0 = fmax(y0, 0), x1 = fmin(x1, size.x), y1 = fmin(y1, size.y);
        if (x1 <= x0 || y1 <= y0) continue;
        [e setScissorRect:(MTLScissorRect) { x0, y0, x1 - x0, y1 - y0 }];
        [e setFragmentBytes:&sheet length:sizeof sheet atIndex:0];
        [e setFragmentTexture:pictures[0] atIndex:0];
        [e setFragmentTexture:pictures[1] atIndex:1];
        [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    }
}

@end

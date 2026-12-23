// What is drawn over the picture: covers, captions and pressed keys.
#import "compose.h"
#import <CoreText/CoreText.h>

enum { VEIL_HIDE, VEIL_LIGHT, VEIL_LOUPE };
enum { TEXT_CAPTION, TEXT_KEYS };
enum { LETTERS_PLATE, LETTERS_BOLD, LETTERS_QUIET };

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
// Between two texts closer than this nothing goes away, the first one waits for the second.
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
    id<MTLTexture> words;    // Of a caption whose words light up: see `paint_words`.
    double room;             // Pixels around it for its shadow.
}
@end
@implementation Sign
@end

// `paint` gets a context with (0, 0) at the bottom left of what lies inside of `room`.
static id<MTLTexture> painted(double w, double h, double room, CGImageAlphaInfo alpha, void (^paint)(CGContextRef)) {
    size_t tw = ceil(w + 2 * room), th = ceil(h + 2 * room);
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef c = CGBitmapContextCreate(NULL, tw, th, 8, tw * 4, space, (uint32_t)alpha);
    CGColorSpaceRelease(space);
    CGContextSetShouldSmoothFonts(c, false);
    CGContextTranslateCTM(c, room, room);
    paint(c);
    MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:tw height:th mipmapped:NO];
    id<MTLTexture> t = [gpu() newTextureWithDescriptor:d];
    [t replaceRegion:MTLRegionMake2D(0, 0, tw, th) mipmapLevel:0 withBytes:CGBitmapContextGetData(c) bytesPerRow:tw * 4];
    CGContextRelease(c);
    return t;
}

static Sign *sign_of(double w, double h, double room, void (^paint)(CGContextRef)) {
    Sign *s = [Sign new];
    s->picture = painted(w, h, room, kCGImageAlphaPremultipliedLast, paint);
    s->room = room;
    return s;
}

static void rounded(CGContextRef c, CGRect r, double radius) {
    CGPathRef path = CGPathCreateWithRoundedRect(r, radius, radius, NULL);
    CGContextAddPath(c, path);
    CGPathRelease(path);
}

NSFont *system_font(double size, NSFontWeight weight) {
    NSFont *f = nil;
    while (!f) f = [NSFont systemFontOfSize:size weight:weight];
    return f;
}

static NSAttributedString *styled(NSString *s, double size, NSFontWeight weight) {
    // The system sets large letters close together, which is harder to read on a phone.
    return [[NSAttributedString alloc] initWithString:s attributes:@{ NSFontAttributeName: system_font(size, weight), NSKernAttributeName: @(0.004 * size), (id)kCTForegroundColorFromContextAttributeName: @YES }];
}

static double width_of(id line) {
    return CTLineGetTypographicBounds((CTLineRef)line, NULL, NULL, NULL) - CTLineGetTrailingWhitespaceWidth((CTLineRef)line);
}

// How the letters of each look are set, in ems.
typedef struct {
    NSFontWeight weight;
    double step;             // From one line to the next.
    double side, above;      // Around the lines.
    double room;             // Around it all for its shadow.
    double least;            // The share of its size that a caption shrinks to before it is cut.
    double need;             // Less room than this beside the camera is not enough.
} Look;

static Look look_of(uint32_t letters) {
    switch (letters) {
        case LETTERS_BOLD: return (Look) { NSFontWeightHeavy, 1.14, 0.12, 0.04, 0.5, 0.5, 5 };
        case LETTERS_QUIET: return (Look) { NSFontWeightMedium, 1.26, 0.1, 0, 1.2, 0.72, 13 };
        default: return (Look) { NSFontWeightSemibold, 1.22, 0.56, 0.3, 0, 0.72, 14 };
    }
}

// Letters `from` to `to`, without the spaces at the end.
static id line_of(CTTypesetterRef setter, NSString *words, long from, long to) {
    while (to > from + 1 && [words characterAtIndex:to - 1] == ' ') to--;
    return CFBridgingRelease(CTTypesetterCreateLine(setter, CFRangeMake(from, to - from)));
}

// `words` on at most two lines no wider than `wide`, or nil. With `cut` it breaks a word that is too long and ends
// in an ellipsis rather than not to fit.
static NSArray *lines_of(NSString *words, double size, NSFontWeight weight, double wide, bool cut) {
    long asked = [words rangeOfString:@"\n"].location;
    words = [words stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
    NSAttributedString *all = styled(words, size, weight);
    CTTypesetterRef setter = CTTypesetterCreateWithAttributedString((CFAttributedStringRef)all);
    long n = all.length;
    NSArray *lines = asked == NSNotFound ? @[ line_of(setter, words, 0, n) ] : @[ line_of(setter, words, 0, asked), line_of(setter, words, asked + 1, n) ];
    double widest = 0;
    for (id l in lines) widest = fmax(widest, width_of(l));
    if (widest > wide) {
        long (^turn)(double) = ^long(double room) { return CTTypesetterSuggestLineBreak(setter, 0, room); };
        bool (^fits)(double) = ^bool(double room) { long one = turn(room); return one + CTTypesetterSuggestLineBreak(setter, one, room) >= n; };
        CFStringTokenizerRef parts = CFStringTokenizerCreate(NULL, (CFStringRef)words, CFRangeMake(0, n), kCFStringTokenizerUnitLineBreak, NULL);
        bool (^whole)(long) = ^bool(long at) { return at >= n || (CFStringTokenizerGoToTokenAtIndex(parts, at) && CFStringTokenizerGetCurrentTokenRange(parts).location == at); };
        lines = nil;
        if (fits(wide) && (cut || whole(turn(wide)))) {
            // The narrowest that still takes two lines makes them about as long as each other.
            double lo = wide / 2, hi = wide;
            while (hi - lo > 1) {
                double mid = (lo + hi) / 2;
                if (fits(mid) && (cut || whole(turn(mid)))) hi = mid; else lo = mid;
            }
            lines = @[ line_of(setter, words, 0, turn(hi)), line_of(setter, words, turn(hi), n) ];
        } else if (cut) {
            long first = turn(wide);
            id dots = CFBridgingRelease(CTLineCreateWithAttributedString((CFAttributedStringRef)styled(@"…", size, weight)));
            lines = @[ line_of(setter, words, 0, first), CFBridgingRelease(CTLineCreateTruncatedLine((CTLineRef)line_of(setter, words, first, n), wide, kCTLineTruncationEnd, (CTLineRef)dots)) ];
        }
        CFRelease(parts);
    }
    CFRelease(setter);
    return lines;
}

// A caption broken into lines, in pixels.
@interface Lines : NSObject {
@public
    NSString *words;
    Look look;
    double full, size;       // Of the letters, as asked for and as they fit.
    NSArray *lines;
    double w, h;             // With what lies around the lines.
}
@end
@implementation Lines

- (instancetype)initWithWords:(NSString *)all letters:(uint32_t)letters size:(double)em wide:(double)wide {
    self = [super init];
    words = all;
    look = look_of(letters);
    full = size = em;
    while (!(lines = lines_of(words, size, look.weight, wide - 2 * look.side * em, size < look.least * full))) size *= 0.92;
    double widest = 0;
    for (id l in lines) widest = fmax(widest, width_of(l));
    w = ceil(widest + 2 * look.side * size);
    h = ceil(lines.count * round(look.step * size) + 2 * look.above * size);
    return self;
}

// Puts `c` where line `i` starts.
- (void)start:(NSUInteger)i in:(CGContextRef)c {
    double step = round(look.step * size);
    // Half the height of a capital above and below the middle of its line.
    CGContextSetTextPosition(c, (w - width_of(lines[i])) / 2, round(h - look.above * size - (i + 0.5) * step - 0.352 * size));
}

- (void)write:(CGContextRef)c {
    for (NSUInteger i = 0; i < lines.count; i++) {
        [self start:i in:c];
        CTLineDraw((CTLineRef)lines[i], c);
    }
}

- (void)outline:(CGContextRef)c edge:(double)edge {
    CGContextSaveGState(c);
    CGContextSetTextDrawingMode(c, kCGTextStroke);
    CGContextSetLineWidth(c, 2 * edge);
    CGContextSetLineJoin(c, kCGLineJoinRound);
    CGContextSetRGBStrokeColor(c, 0.05, 0.05, 0.055, 1);
    [self write:c];
    CGContextRestoreGState(c);
}

@end

// The shadow of the caption with a line of `edge` pixels around each letter, without what casts it.
static void cast(CGContextRef c, Lines *b, double edge, double down, double blur, double alpha) {
    double away = 4 * (b->w + b->h);
    CGColorRef dark = CGColorCreateSRGB(0, 0, 0, alpha);
    CGContextSaveGState(c);
    CGContextSetShadowWithColor(c, CGSizeMake(away, -down), blur, dark);
    // In one piece, or each letter would darken the ones before it.
    CGContextBeginTransparencyLayer(c, NULL);
    CGContextTranslateCTM(c, -away, 0);
    [b outline:c edge:edge];
    CGContextEndTransparencyLayer(c);
    CGContextRestoreGState(c);
    CGColorRelease(dark);
}

// The caption with all of its words in the shade of grey `calm`.
static void paint_caption(CGContextRef c, Lines *b, uint32_t letters, double calm) {
    double w = b->w, h = b->h, full = b->full, size = b->size;
    if (letters == LETTERS_PLATE) {
        // So dense that the words under it do not mix with these. The rim is for dark pictures.
        double hair = fmax(1, 0.022 * full);
        rounded(c, CGRectMake(0, 0, w, h), 0.42 * full);
        CGContextSetRGBFillColor(c, 0.06, 0.06, 0.075, 0.9);
        CGContextFillPath(c);
        rounded(c, CGRectMake(hair / 2, hair / 2, w - hair, h - hair), 0.42 * full - hair / 2);
        CGContextSetRGBStrokeColor(c, 1, 1, 1, 0.09);
        CGContextSetLineWidth(c, hair);
        CGContextStrokePath(c);
    } else if (letters == LETTERS_BOLD) {
        double edge = 0.085 * size;
        cast(c, b, edge, 0.05 * size, 0.3 * size, 0.5);
        [b outline:c edge:edge];
    } else {
        // A cloud that makes white letters readable on white, and what sets them off from it.
        cast(c, b, 0.22 * size, 0, 0.9 * size, 0.5);
        cast(c, b, 0.03 * size, 0.02 * size, 0.14 * size, 0.75);
    }
    CGContextSetTextDrawingMode(c, kCGTextFill);
    CGContextSetRGBFillColor(c, calm, calm, calm, 1);
    [b write:c];
}

// Which word each pixel belongs to, in green, and how much of it a letter covers, in red. `starts` are the letters
// that words start at.
static void paint_words(CGContextRef c, Lines *b, const CFIndex *starts, size_t n) {
    double step = round(b->look.step * b->size);
    for (NSUInteger i = 0; i < b->lines.count; i++) {
        double x0 = (b->w - width_of(b->lines[i])) / 2;
        // From where to where each word goes. In a line from right to left the first one is the last.
        double from[n], to[n];
        for (size_t k = 0; k < n; k++) from[k] = INFINITY, to[k] = -INFINITY;
        for (id run in (__bridge NSArray *)CTLineGetGlyphRuns((CTLineRef)b->lines[i])) {
            CFIndex count = CTRunGetGlyphCount((CTRunRef)run);
            CGPoint at[count];
            CGSize on[count];
            CFIndex letter[count];
            CTRunGetPositions((CTRunRef)run, CFRangeMake(0, 0), at);
            CTRunGetAdvances((CTRunRef)run, CFRangeMake(0, 0), on);
            CTRunGetStringIndices((CTRunRef)run, CFRangeMake(0, 0), letter);
            for (CFIndex g = 0; g < count; g++) {
                size_t k = 0;
                while (k + 1 < n && starts[k + 1] <= letter[g]) k++;
                if ([NSCharacterSet.whitespaceAndNewlineCharacterSet characterIsMember:[b->words characterAtIndex:letter[g]]]) continue;
                from[k] = fmin(from[k], at[g].x), to[k] = fmax(to[k], at[g].x + on[g].width);
            }
        }
        // Each reaches half way to the next, so that all of every letter is in one.
        for (size_t k = 0; k < n; k++) {
            if (from[k] == INFINITY) continue;
            double left = -INFINITY, right = INFINITY, middle = (from[k] + to[k]) / 2;
            for (size_t o = 0; o < n; o++) {
                if (o == k || from[o] == INFINITY) continue;
                if ((from[o] + to[o]) / 2 < middle) left = fmax(left, (to[o] + from[k]) / 2); else right = fmin(right, (to[k] + from[o]) / 2);
            }
            left = fmax(round(x0 + left), -b->look.room * b->full), right = fmin(round(x0 + right), b->w + b->look.room * b->full);
            double top = i == 0 ? b->h + b->look.room * b->full : round(b->h - b->look.above * b->size - i * step);
            double bottom = i + 1 == b->lines.count ? -b->look.room * b->full : round(b->h - b->look.above * b->size - (i + 1) * step);
            CGContextSetRGBFillColor(c, 0, (k + 1) / 255.0, 0, 1);
            CGContextFillRect(c, CGRectMake(left, bottom, right - left, top - bottom));
        }
    }
    CGContextSetBlendMode(c, kCGBlendModePlusLighter);
    CGContextSetRGBFillColor(c, 1, 0, 0, 1);
    for (NSUInteger i = 0; i < b->lines.count; i++) for (id run in (__bridge NSArray *)CTLineGetGlyphRuns((CTLineRef)b->lines[i])) {
        // Emoji have colours of their own.
        CTFontRef font = CFDictionaryGetValue(CTRunGetAttributes((CTRunRef)run), kCTFontAttributeName);
        if (CTFontGetSymbolicTraits(font) & kCTFontTraitColorGlyphs) continue;
        [b start:i in:c];
        CTRunDraw((CTRunRef)run, c, CFRangeMake(0, 0));
    }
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

typedef struct {
    simd_float4 at;  // Left, top, right and bottom of all the places it is in, in pixels.
    double wide;     // The camera itself. It may go from one side to the other.
} Seen;

// Where the camera is while text `k` shows. As long as it stays where the bubble of the edit is, it counts as that,
// however small a zoom makes it.
static Seen camera_during(Plan *plan, unsigned kind, long k, long i, simd_float2 size) {
    const Frame *f = plan->frames.bytes;
    const CaptionStyle *c = &plan->lettering;
    simd_float2 home = simd_make_float2(c->cam_x, c->cam_y) * size, far = simd_make_float2(c->cam_w, c->cam_h) * size / 2;
    simd_float2 slack = 0.01f * fminf(size.x, size.y);
    simd_float4 all = { INFINITY, INFINITY, -INFINITY, -INFINITY };
    float wide = 0;
    for (int way = -1; way <= 1; way += 2) for (long j = i; j >= 0 && j < plan.count && text_held(plan, kind, j) == k; j += way) {
        if (f[j].cam_alpha <= 0) continue;
        simd_float2 mid = simd_make_float2(f[j].cam_x, f[j].cam_y) * size, reach = simd_make_float2(f[j].cam_w, f[j].cam_h) * size / 2;
        if (c->cam_w > 0 && simd_all(simd_abs(mid - home) + reach <= far + slack)) mid = home, reach = far;
        all.xy = simd_min(all.xy, mid - reach);
        all.zw = simd_max(all.zw, mid + reach);
        wide = fmaxf(wide, 2 * reach.x);
    }
    return (Seen) { all, wide };
}

typedef struct {
    double middle, wide;
    double top, bottom, at;  // How high it may stand and how low, and how far down between them it does.
} Room;

static double top_in(Room r, double h) { return r.top + r.at * (r.bottom - r.top - h); }

// Room for text of the style `c` in a video of `size` with the camera at `cam`. In this order: where it belongs,
// narrower, beside the camera, and above or below it. It follows from where the camera is and not from the text,
// so that texts that follow each other do not jump about.
static Room room_for(const CaptionStyle *c, Seen camera, simd_float2 size) {
    simd_float4 cam = camera.at;
    double unit = fmin(size.x, size.y), em = c->em * unit, apart = 0.02 * unit, edge = c->side * 2 / 3 * size.x;
    Look look = look_of(c->letters);
    double want = fmin(c->wide * em, (1 - 2 * c->side) * size.x), need = fmin(want, look.need * em), tall = 2 * (look.step + look.above) * em;
    Room r = { size.x / 2, want, c->top * size.y, c->bottom * size.y, c->at };
    double high = top_in(r, tall), low = high + tall, gap = 0.034 * unit;
    if (cam.z < cam.x || cam.w < high - gap || cam.y > low + gap || cam.x > r.middle + want / 2 || cam.z < r.middle - want / 2) return r;
    double left = cam.x - apart, right = cam.z + apart, half = fmax(left - r.middle, r.middle - right);
    if (2 * half >= need) return r.wide = fmin(want, 2 * half), r;
    double from = left - edge > size.x - edge - right ? edge : right, to = from == edge ? left : size.x - edge;
    if (to - from >= need) return r.middle = (from + to) / 2, r.wide = fmin(want, to - from), r;
    // A camera as wide as the screen next to it is read over, like any picture.
    if (camera.wide >= 0.6 * size.x) return r;
    double over = cam.y - apart - tall, under = cam.w + apart;
    bool up = over >= r.top, down = under + tall <= r.bottom;
    if (up && (!down || high - over <= under - high)) r.bottom = cam.y - apart, r.at = 1;
    else if (down) r.top = under, r.at = 0;
    return r;
}

// How light the words are that are not being said. Beside a colour they need not step back, and with only a shadow
// behind them they cannot step back far.
static double calm_of(const CaptionStyle *c) { return c->rgb != 0xFFFFFF ? 1 : (double[]) { 0.62, 0.76, 0.86 }[c->letters]; }

static NSString *words_of(Plan *plan, long k) {
    const Text *t = (const Text *)plan->labels.bytes + k;
    return [[NSString alloc] initWithBytes:(const char *)plan->words.bytes + t->from length:t->len encoding:NSUTF8StringEncoding];
}

// Quarters of an em, or a camera that moves would need a new layout for each frame.
static double stepped(double wide, double em) { return floor(wide / em * 4) / 4 * em; }

// The words of text `k`.
static const Beat *beats_of(Plan *plan, long k, size_t *n) {
    const Beat *all = plan->beats.bytes;
    const Text *t = (const Text *)plan->labels.bytes + k;
    size_t lo = 0, hi = plan->beats.length / sizeof *all;
    while (lo < hi) {
        size_t mid = (lo + hi) / 2;
        if (all[mid].from < t->from) lo = mid + 1; else hi = mid;
    }
    size_t end = lo;
    while (end < plan->beats.length / sizeof *all && all[end].from < t->from + t->len) end++;
    *n = end - lo;
    return all + lo;
}

// Frames before and after one that a word shares its light with the words around it. The one that is said gets the
// most, from the first frame on that shows its moment.
enum { GLIDE = 2 };

// The two brightest words of caption `k` at frame `i`, which shows it, counted from 1.
static Glow glow_of(Plan *plan, long k, long i) {
    size_t n;
    const Beat *beats = beats_of(plan, k, &n);
    const Frame *f = plan->frames.bytes;
    unsigned on[2 * GLIDE + 1], count = 0, here = 0;
    for (long j = i - GLIDE; j <= i + GLIDE; j++) {
        if (text_held(plan, TEXT_CAPTION, j) != k) continue;
        // In a gap that was closed the last word stays.
        long at = j;
        while (text_at(plan, TEXT_CAPTION, at) != k) at--;
        unsigned word = 0;
        while (word < n && beats[word].a <= f[at].src) word++;
        on[count++] = word;
        if (j == i) here = word;
    }
    unsigned other = 0, most = 0, mine = 0;
    for (unsigned a = 0; a < count; a++) {
        unsigned times = 0;
        for (unsigned b = 0; b < count; b++) times += on[b] == on[a];
        if (on[a] == here) mine = times; else if (times > most) most = times, other = on[a];
    }
    return (Glow) { .word = { here, other }, .much = { eased(mine / (double)count), eased(most / (double)count) } };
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
    for (uint32_t letters = LETTERS_PLATE; letters <= LETTERS_QUIET; letters++) (void)[[Lines alloc] initWithWords:@"A" letters:letters size:40 wide:400];
    keys(@"⌘A", 40);
}

- (Sign *)caption:(long)k of:(Plan *)plan size:(double)em wide:(double)wide {
    const CaptionStyle *c = &plan->lettering;
    NSString *words = words_of(plan, k);
    size_t n;
    const Beat *beats = beats_of(plan, k, &n);
    bool white = c->rgb == 0xFFFFFF;
    return [self sign:[NSString stringWithFormat:@"%u %d %zu %g %g %@", c->letters, white, n, wide, em, words] made:^{
        Lines *b = [[Lines alloc] initWithWords:words letters:c->letters size:em wide:wide];
        double room = ceil(b->look.room * em);
        Sign *s = sign_of(b->w, b->h, room, ^(CGContextRef g) { paint_caption(g, b, c->letters, n ? calm_of(c) : 1); });
        if (n == 0) return s;
        CFIndex starts[n];
        const char *text = (const char *)plan->words.bytes;
        uint32_t from = ((const Text *)plan->labels.bytes)[k].from;
        for (size_t i = 0; i < n; i++) starts[i] = [[NSString alloc] initWithBytes:text + from length:beats[i].from - from encoding:NSUTF8StringEncoding].length;
        const CFIndex *first = starts;
        s->words = painted(b->w, b->h, room, kCGImageAlphaNoneSkipLast, ^(CGContextRef g) { paint_words(g, b, first, n); });
        return s;
    }];
}

- (Sign *)sign:(NSString *)key made:(Sign *(^)(void))make {
    Sign *s = [signs objectForKey:key];
    if (!s) [signs setObject:s = make() forKey:key];
    return s;
}

- (void)draw:(Plan *)plan frame:(long)i size:(simd_float2)size on:(id<MTLRenderCommandEncoder>)e {
    double unit = fmin(size.x, size.y), covered = 0, high = 0, low = 0;
    for (unsigned kind = TEXT_CAPTION; kind <= TEXT_KEYS; kind++) {
        // Pressed keys stand where a caption on a plate would, at the bottom.
        CaptionStyle c = plan->lettering;
        if (kind == TEXT_KEYS) c.letters = LETTERS_PLATE, c.rgb = 0xFFFFFF, c.em = 0.043f, c.wide = 24, c.at = 1;
        // How much of the last moments each of the two latest texts was there.
        long n = MAX(1, lround(TEXT_FADE * plan->fps)), shown[2] = { -1, -1 };
        double part[2] = { 0, 0 };
        for (long j = i - n + 1; j <= i; j++) {
            long k = text_held(plan, kind, j);
            if (k < 0) continue;
            // Two captions over each other are not to be read, so the next one is there at once.
            if (kind == TEXT_CAPTION) shown[1] = k;
            else if (k != shown[1]) shown[0] = shown[1], part[0] = part[1], shown[1] = k, part[1] = 0;
            part[1] += 1.0 / n;
        }
        if (shown[1] < 0) continue;
        float there = eased(part[0] + part[1]);
        Sheet sheet = { .alpha = there, .later = (float)(part[1] / (part[0] + part[1])) };
        for (int l = 0; l < 3; l++) sheet.light[l] = (c.rgb >> (16 - 8 * l) & 255) / 255.0f - (float)calm_of(&c);
        double top = 0, bottom = 0, x0 = size.x, y0 = size.y, x1 = 0, y1 = 0;
        for (int l = 0; l < 2; l++) {
            long k = shown[l] < 0 ? shown[1] : shown[l];
            // While it goes, the frames it was on are behind.
            long on = i;
            while (text_held(plan, kind, on) != k) on--;
            double em = c.em * unit, h = round(0.078 * unit);
            Room room = room_for(&c, camera_during(plan, kind, k, on, size), size);
            Sign *s;
            if (kind == TEXT_CAPTION) {
                s = [self caption:k of:plan size:em wide:stepped(room.wide, em)];
                if (s->words) sheet.glow[l] = glow_of(plan, k, on);
            } else {
                NSString *words = words_of(plan, k);
                s = [self sign:[NSString stringWithFormat:@"keys %g %@", h, words] made:^{ return keys(words, h); }];
                // They make way for a caption that is there already.
                double apart = 0.022 * unit;
                if (low > room.bottom - h - apart && high < room.bottom + apart) room.bottom += (fmin(high - apart, room.bottom) - room.bottom) * covered;
            }
            double tall = s->picture.height - 2 * s->room, x = round(room.middle - s->picture.width / 2.0), y = round(top_in(room, tall) - s->room + (1 - there) * 0.014 * unit);
            sheet.at[l] = simd_make_int2(x, y);
            double share = l ? sheet.later : 1 - sheet.later;
            top += share * (y + s->room), bottom += share * (y + s->room + tall);
            x0 = fmin(x0, x), y0 = fmin(y0, y), x1 = fmax(x1, x + s->picture.width), y1 = fmax(y1, y + s->picture.height);
            [e setFragmentTexture:s->picture atIndex:l];
            [e setFragmentTexture:s->words ?: s->picture atIndex:2 + l];
        }
        covered = there, high = top, low = bottom;
        x0 = fmax(x0, 0), y0 = fmax(y0, 0), x1 = fmin(x1, size.x), y1 = fmin(y1, size.y);
        if (x1 <= x0 || y1 <= y0) continue;
        [e setScissorRect:(MTLScissorRect) { x0, y0, x1 - x0, y1 - y0 }];
        [e setFragmentBytes:&sheet length:sizeof sheet atIndex:0];
        [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    }
}

@end

bool caption_in(Plan *plan, long i, simd_float2 size, simd_float4 *box) {
    long k = text_held(plan, TEXT_CAPTION, i);
    if (k < 0) return false;
    const CaptionStyle *c = &plan->lettering;
    double em = c->em * fmin(size.x, size.y);
    Room room = room_for(c, camera_during(plan, TEXT_CAPTION, k, i, size), size);
    Lines *b = [[Lines alloc] initWithWords:words_of(plan, k) letters:c->letters size:em wide:stepped(room.wide, em)];
    *box = simd_make_float4(room.middle - b->w / 2, top_in(room, b->h), b->w, b->h);
    return true;
}

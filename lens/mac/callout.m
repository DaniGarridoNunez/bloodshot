// Words and arrows that somebody put on the recorded picture. They are drawn on a layer of their own, which
// `compose` lays between the picture and the camera.
#import "compose.h"
#import <CoreText/CoreText.h>

enum { CALL_TEXT, CALL_PLATE, CALL_ARROW };

// Seconds of the video.
static const double SPRING = 0.42;
static const double DRAW = 0.35;
static const double LEAVE = 0.18;

// Ems. The type is set once at this many points and scaled from there, so that a line breaks at the same
// letter in a small window and in a 4K file.
static const double EM = 100;
static const double STEP = 1.2;
static const double SIDE = 0.46;
static const double ABOVE = 0.2;
// The edge around words without a plate, on each side of a stroke.
static const double EDGE = 0.05;
// How much of a dark one there is. A full black line around white words looks like a comic.
static const float DARK = 0.72f;
// Around all of it, for the edge and the shadow.
static const double ROOM = 0.7;

static float eased(double x) {
    x = fmin(fmax(x, 0), 1);
    return (float)(x * x * (3 - 2 * x));
}

// Words set in lines.
@interface Setting : NSObject {
@public
    NSString *words;
    NSArray *lines;          // Of CTLine.
    double w, h;             // Of the plate, in ems.
}
@end

@implementation Setting

- (instancetype)initWithWords:(NSString *)s wide:(double)wide {
    self = [super init];
    words = s;
    NSMutableArray *all = [NSMutableArray array];
    // The system sets letters of this size closer together than reads well on a phone.
    NSDictionary *type = @{ NSFontAttributeName: [NSFont systemFontOfSize:EM weight:NSFontWeightSemibold], NSKernAttributeName: @(0.004 * EM), (id)kCTForegroundColorFromContextAttributeName: @YES };
    double widest = 0;
    for (NSString *part in [s componentsSeparatedByString:@"\n"]) {
        NSAttributedString *styled = [[NSAttributedString alloc] initWithString:part attributes:type];
        CTTypesetterRef setter = CTTypesetterCreateWithAttributedString((CFAttributedStringRef)styled);
        CFIndex from = 0, n = styled.length;
        do {
            CFIndex long_ = n ? CTTypesetterSuggestLineBreak(setter, from, wide * EM) : 0;
            id line = CFBridgingRelease(CTTypesetterCreateLine(setter, CFRangeMake(from, long_)));
            [all addObject:line];
            widest = fmax(widest, [Setting width:line]);
            from += long_;
        } while (from < n);
        CFRelease(setter);
    }
    lines = all;
    w = widest / EM + 2 * SIDE;
    h = lines.count * STEP + 2 * ABOVE;
    return self;
}

// Without the space it may end in, in points.
+ (double)width:(id)line {
    return CTLineGetTypographicBounds((CTLineRef)line, NULL, NULL, NULL) - CTLineGetTrailingWhitespaceWidth((CTLineRef)line);
}

// Where line `i` starts, from the middle, in points.
- (double)left:(NSUInteger)i { return -[Setting width:lines[i]] / 2; }

@end

static Setting *set(Bytes bytes, size_t n, double wide) {
    return [[Setting alloc] initWithWords:[[NSString alloc] initWithBytes:bytes length:n encoding:NSUTF8StringEncoding] ?: @"" wide:wide];
}

void lens_letters(Bytes words, size_t n, float wide, Caret *carets, size_t cap, Block *out) {
    @autoreleasepool {
        Setting *s = set(words, n, wide);
        __block uint32_t found = 0;
        __block NSUInteger row = 0;
        // Where the part begins that this line is of, as each part between two breaks counts from 0.
        __block CFIndex part = 0;
        __block uint32_t at = 0;
        void (^put)(CFIndex) = ^(CFIndex i) {
            double x = [s left:row] + CTLineGetOffsetForStringIndex((CTLineRef)s->lines[row], i - part, NULL);
            if (found < cap) carets[found] = (Caret) { at, (uint32_t)row, (float)(x / EM) };
            found++;
        };
        CFIndex (^end)(void) = ^CFIndex { CFRange r = CTLineGetStringRange((CTLineRef)s->lines[row]); return part + r.location + r.length; };
        [s->words enumerateSubstringsInRange:NSMakeRange(0, s->words.length) options:NSStringEnumerationByComposedCharacterSequences usingBlock:^(NSString *letter, NSRange r, NSRange around, BOOL *stop) {
            bool breaks = [letter isEqual:@"\n"];
            if (!breaks && (CFIndex)r.location >= end()) row++;
            put(r.location);
            if (breaks) row++, part = NSMaxRange(r);
            at += [letter lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
        }];
        put(s->words.length);
        *out = (Block) { (float)s->w, (float)s->h, (float)STEP, found };
    }
}

// Words as a picture, for whatever size they show at.
@interface Print : NSObject {
@public
    id<MTLTexture> sharp;    // The plate and the letters.
    id<MTLTexture> soft;     // Their shadow, in few pixels.
    simd_float2 ems;         // What both show.
}
@end
@implementation Print
@end

static bool is_light(uint32_t rgb) { return 0.2126 * (rgb >> 16 & 255) + 0.7152 * (rgb >> 8 & 255) + 0.0722 * (rgb & 255) > 160; }

// What can be read on `rgb`, or around it.
static uint32_t against(uint32_t rgb) { return is_light(rgb) ? 0x141417 : 0xFFFFFF; }

static void ink(CGContextRef c, uint32_t rgb, double alpha) {
    CGContextSetRGBFillColor(c, (rgb >> 16 & 255) / 255.0, (rgb >> 8 & 255) / 255.0, (rgb & 255) / 255.0, alpha);
    CGContextSetRGBStrokeColor(c, (rgb >> 16 & 255) / 255.0, (rgb >> 8 & 255) / 255.0, (rgb & 255) / 255.0, alpha);
}

// A box around the middle whose corners bend as softly as those of the camera.
static void plate(CGContextRef c, double w, double h, double r) {
    double e = fmin(1.528 * r, fmin(w, h) / 2), far = e * (1 - 0.8227);
    CGContextBeginPath(c);
    CGContextMoveToPoint(c, -w / 2 + e, -h / 2);
    // Around from the lower right: which way the edge runs into each corner, and which way out of it.
    const double way[5][2] = { { 1, 0 }, { 0, 1 }, { -1, 0 }, { 0, -1 }, { 1, 0 } };
    for (int i = 0; i < 4; i++) {
        double x = i < 2 ? w / 2 : -w / 2, y = i == 1 || i == 2 ? h / 2 : -h / 2;
        double ax = way[i][0], ay = way[i][1], bx = way[i + 1][0], by = way[i + 1][1];
        CGContextAddLineToPoint(c, x - ax * e, y - ay * e);
        CGContextAddCurveToPoint(c, x - ax * far, y - ay * far, x + bx * far, y + by * far, x + bx * e, y + by * e);
    }
    CGContextClosePath(c);
}

static void letters(CGContextRef c, Setting *s, CGTextDrawingMode mode) {
    CGContextSetTextDrawingMode(c, mode);
    for (NSUInteger i = 0; i < s->lines.count; i++) {
        // Half the height of a capital above and below the middle of its line.
        CGContextSetTextPosition(c, [s left:i], ((s->lines.count - 1) / 2.0 - i) * STEP * EM - 0.352 * EM);
        CTLineDraw((CTLineRef)s->lines[i], c);
    }
}

// `per` pixels to an em. `paint` gets a context with (0, 0) in the middle and `EM` units to an em.
static id<MTLTexture> print(simd_float2 ems, double per, void (^paint)(CGContextRef)) {
    size_t w = ceil(ems.x * per), h = ceil(ems.y * per);
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef c = CGBitmapContextCreate(NULL, w, h, 8, w * 4, space, (uint32_t)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);
    CGContextSetShouldSmoothFonts(c, false);
    CGContextTranslateCTM(c, w / 2.0, h / 2.0);
    CGContextScaleCTM(c, w / (ems.x * EM), h / (ems.y * EM));
    paint(c);
    MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:w height:h mipmapped:NO];
    id<MTLTexture> t = [gpu() newTextureWithDescriptor:d];
    [t replaceRegion:MTLRegionMake2D(0, 0, w, h) mipmapLevel:0 withBytes:CGBitmapContextGetData(c) bytesPerRow:w * 4];
    CGContextRelease(c);
    return t;
}

static Print *printed(Setting *s, double per, uint32_t rgb, bool plated) {
    Print *p = [Print new];
    p->ems = simd_make_float2(s->w + 2 * ROOM, s->h + 2 * ROOM);
    // A picture of words across all of a 4K video, close up, would be larger than a texture can be.
    per = fmin(per, fmin(16000 / simd_reduce_max(p->ems), sqrt(32e6 / (p->ems.x * p->ems.y))));
    void (^shape)(CGContextRef) = ^(CGContextRef c) {
        if (plated) {
            ink(c, rgb, 1);
            plate(c, s->w * EM, s->h * EM, 0.34 * EM);
            CGContextFillPath(c);
            return;
        }
        CGContextSaveGState(c);
        CGContextSetAlpha(c, is_light(rgb) ? DARK : 1);
        CGContextBeginTransparencyLayer(c, NULL);
        ink(c, against(rgb), 1);
        CGContextSetLineWidth(c, 2 * EDGE * EM);
        CGContextSetLineJoin(c, kCGLineJoinRound);
        letters(c, s, kCGTextStroke);
        CGContextEndTransparencyLayer(c);
        CGContextRestoreGState(c);
    };
    p->sharp = print(p->ems, per, ^(CGContextRef c) {
        shape(c);
        ink(c, plated ? against(rgb) : rgb, 1);
        letters(c, s, kCGTextFill);
    });
    const double few = 20;
    p->soft = print(p->ems, few, ^(CGContextRef c) {
        // The shape itself is far outside. Only its shadow falls in here.
        double away = 2 * p->ems.x;
        CGColorRef dark = CGColorCreateSRGB(0, 0, 0, plated ? 0.3 : 0.34);
        // A shadow does not follow the scale of its context.
        CGContextSetShadowWithColor(c, CGSizeMake(away * few, -0.1 * few), 0.5 * few, dark);
        CGColorRelease(dark);
        CGContextTranslateCTM(c, -away * EM, 0);
        CGContextBeginTransparencyLayer(c, NULL);
        shape(c);
        CGContextEndTransparencyLayer(c);
    });
    return p;
}

@implementation Callouts {
    NSCache<NSString *, Print *> *prints;
    // The layer as last drawn, and all that it was drawn from.
    id<MTLTexture> layer;
    NSData *drawn;
    NSArray<Print *> *shown;
}

- (instancetype)init {
    self = [super init];
    prints = [NSCache new];
    prints.countLimit = 12;
    return self;
}

+ (void)warmUp {
    printed([[Setting alloc] initWithWords:@"A" wide:10], 40, 0, true);
    for (NSString *name in @[ @"letters", @"arrow" ]) draw_state(name, MTLPixelFormatRGBA8Unorm);
    draw_state(@"compose callouts", MTLPixelFormatBGRA8Unorm);
}

- (Print *)print:(const Callout *)c of:(Plan *)plan per:(double)per {
    NSData *words = [plan->said subdataWithRange:NSMakeRange(c->from, c->len)];
    NSString *key = [NSString stringWithFormat:@"%g %g %x %u %@", per, c->wide, c->rgb, c->kind, [words base64EncodedStringWithOptions:0]];
    Print *p = [prints objectForKey:key];
    if (!p) [prints setObject:p = printed(set(words.bytes, words.length, c->wide), per, c->rgb, c->kind == CALL_PLATE) forKey:key];
    return p;
}

static simd_float4 color(uint32_t rgb) { return simd_make_float4(rgb >> 16 & 255, rgb >> 8 & 255, rgb & 255, 255) / 255; }

// Bends a little upwards, whichever way it points, and is straight when it stands. `drawn` is how much of it is
// there from its start on.
static void lay_arrow(Mark *m, simd_float2 from, simd_float2 to, float unit, float drawn) {
    simd_float2 way = to - from;
    float length = fmaxf(simd_length(way), 1), w = fminf(0.0085f * unit, 0.1f * length);
    simd_float2 bow = (from + to) / 2 + simd_make_float2(way.y, -way.x) * 0.17f * way.x / length;
    // The tip is round, and stops short of what it points at.
    to -= simd_normalize(to - bow) * fminf(0.9f * w, 0.4f * length);
    simd_float2 near = simd_mix(from, bow, (simd_float2)drawn), end = simd_mix(near, simd_mix(bow, to, (simd_float2)drawn), (simd_float2)drawn);
    m->curve[0] = from, m->curve[1] = near, m->curve[2] = end;
    simd_float2 back = simd_normalize(simd_length(end - near) > 0.01f ? near - end : -way);
    float barb = fminf(4.6f * w, 0.42f * length) * eased(drawn / 0.6), c = cosf(0.66f) * barb, s = sinf(0.66f) * barb;
    m->barbs[0] = end + simd_make_float2(c * back.x - s * back.y, s * back.x + c * back.y);
    m->barbs[1] = end + simd_make_float2(c * back.x + s * back.y, -s * back.x + c * back.y);
    m->tail = 0.3f * w, m->tip = 0.3f * w + 0.2f * w * drawn;
    m->edge = 0.24f * w;
}

- (id<MTLTexture>)draw:(Plan *)plan at:(double)src speed:(double)speed over:(const Shot *)shot on:(id<MTLCommandBuffer>)work {
    const Callout *all = plan->callouts.bytes;
    size_t n = plan->callouts.length / sizeof *all;
    NSMutableData *marks = [NSMutableData data];
    NSMutableArray<Print *> *used = [NSMutableArray array];
    simd_float2 card = shot->card.zw;
    // Words lie over arrows, which may well start under them.
    for (int texts = 0; texts < 2; texts++) for (size_t i = 0; i < n; i++) {
        const Callout *c = &all[i];
        if ((c->kind != CALL_ARROW) != texts || (texts && c->len == 0)) continue;
        // It is on its way before it begins, so that its first picture is whole.
        double in = 1 - (c->a - src) / ((texts ? SPRING : DRAW) * speed), out = (src - c->b) / (LEAVE * speed);
        if (in <= 0 || out >= 1) continue;
        in = fmin(in, 1);
        Mark m = {
            .size = shot->size, .was_center = shot->was.center, .now_center = shot->now.center, .was_zoom = shot->was.zoom, .now_zoom = shot->now.zoom,
            .alpha = eased(in / (texts ? 0.3 : 0.12)) * (1 - eased(out)),
        };
        simd_float2 at = shot->card.xy + (simd_make_float2(c->x, c->y) * 2 - 1) * card;
        if (texts) {
            float em = c->size * 2 * card.y, size = em * (1 - 0.26 * (1 - in) * exp(-4.5 * in) * cos(8 * in));
            // Half as fine again as it shows, so that it is as sharp between two pixels as on one.
            Print *p = [self print:c of:plan per:1.5 * em * exp2(ceil(log2(shot->now.zoom)))];
            [used addObject:p];
            m.at = simd_make_float4(at, p->ems * size / 2);
        } else {
            simd_float2 to = shot->card.xy + (simd_make_float2(c->to_x, c->to_y) * 2 - 1) * card;
            lay_arrow(&m, at, to, 2 * sqrtf(card.x * card.y), 1 - powf(1 - in, 2.2f));
            m.ink = color(c->rgb);
            m.rim = color(against(c->rgb)) * (is_light(c->rgb) ? DARK : 1);
            simd_float2 lo = simd_min(simd_min(m.curve[0], m.curve[1]), simd_min(m.curve[2], simd_min(m.barbs[0], m.barbs[1])));
            simd_float2 hi = simd_max(simd_max(m.curve[0], m.curve[1]), simd_max(m.curve[2], simd_max(m.barbs[0], m.barbs[1])));
            m.at = simd_make_float4((lo + hi) / 2, (hi - lo) / 2 + 20 * m.edge);
        }
        [marks appendBytes:&m length:sizeof m];
    }
    if (marks.length == 0) return nil;
    bool fits = layer.width == (NSUInteger)shot->size.x && layer.height == (NSUInteger)shot->size.y;
    if (fits && [drawn isEqual:marks] && [shown isEqual:used]) return layer;
    if (!fits) layer = private_texture(MTLPixelFormatRGBA8Unorm, shot->size.x, shot->size.y, false);
    drawn = marks;
    shown = used;

    MTLRenderPassDescriptor *d = [MTLRenderPassDescriptor renderPassDescriptor];
    d.colorAttachments[0].texture = layer;
    d.colorAttachments[0].loadAction = MTLLoadActionClear;
    d.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0);
    d.colorAttachments[0].storeAction = MTLStoreActionStore;
    id<MTLRenderCommandEncoder> e = [work renderCommandEncoderWithDescriptor:d];
    const Mark *m = marks.bytes;
    size_t count = marks.length / sizeof *m, arrows = count - used.count;
    for (size_t i = 0; i < count; i++) {
        simd_float2 was = (m[i].at.xy - m[i].was_center) * m[i].was_zoom, now = (m[i].at.xy - m[i].now_center) * m[i].now_zoom;
        simd_float2 lo = simd_min(was - m[i].at.zw * m[i].was_zoom, now - m[i].at.zw * m[i].now_zoom) + shot->size / 2;
        simd_float2 hi = simd_max(was + m[i].at.zw * m[i].was_zoom, now + m[i].at.zw * m[i].now_zoom) + shot->size / 2;
        lo = simd_clamp(floor(lo), 0, shot->size), hi = simd_clamp(ceil(hi), 0, shot->size);
        if (hi.x <= lo.x || hi.y <= lo.y) continue;
        [e setScissorRect:(MTLScissorRect) { lo.x, lo.y, hi.x - lo.x, hi.y - lo.y }];
        [e setRenderPipelineState:draw_state(i < arrows ? @"arrow" : @"letters", layer.pixelFormat)];
        [e setFragmentBytes:&m[i] length:sizeof m[i] atIndex:0];
        if (i >= arrows) {
            [e setFragmentTexture:used[i - arrows]->sharp atIndex:0];
            [e setFragmentTexture:used[i - arrows]->soft atIndex:1];
        }
        [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    }
    [e endEncoding];
    return layer;
}

@end

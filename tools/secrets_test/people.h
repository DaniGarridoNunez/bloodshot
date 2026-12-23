// The second film: people on the screen. A chat with profile pictures of 24, 40 and 64 points, a video call, a
// photo that is dragged, and a page without anybody. In the third one somebody in a call turns away. Nobody in it is real. They are the drawn person of the
// stand-in camera, in other light and with other skin.
#import <CoreImage/CoreImage.h>
#import "person.h"

enum { PEOPLE = 6 };

// What the camera of person `who` sees in its picture `at`.
static CGImageRef filmed(int who, int64_t at, CGRect part) CF_RETURNS_RETAINED {
    static CVPixelBufferRef p;
    static CIContext *with;
    if (!p) {
        with = [CIContext contextWithOptions:@{ kCIContextWorkingColorSpace: NSNull.null }];
        CVPixelBufferCreate(NULL, 1920, 1080, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, (__bridge CFDictionaryRef)@{ (id)kCVPixelBufferIOSurfacePropertiesKey: @{}, (id)kCVPixelBufferMetalCompatibilityKey: @YES }, &p);
    }
    draw_person(p, at);
    static const float light[PEOPLE][3] = { { 1, 1, 1 }, { 0.62f, 0.5f, 0.44f }, { 1, 0.98f, 0.98f }, { 0.45f, 0.36f, 0.33f }, { 0.9f, 0.95f, 1.08f }, { 0.8f, 0.72f, 0.64f } };
    const float *l = light[who % PEOPLE];
    CIImage *i = [[CIImage imageWithCVPixelBuffer:p] imageByApplyingFilter:@"CIColorMatrix" withInputParameters:@{
        @"inputRVector": [CIVector vectorWithX:l[0] Y:0 Z:0 W:0], @"inputGVector": [CIVector vectorWithX:0 Y:l[1] Z:0 W:0], @"inputBVector": [CIVector vectorWithX:0 Y:0 Z:l[2] W:0] }];
    return [with createCGImage:i fromRect:CGRectMake(part.origin.x, 1080 - CGRectGetMaxY(part), part.size.width, part.size.height)];
}

// Draws `i` and notes where the eyes, the nose and the mouth of the person in it are. `part` is what `i` shows of the
// camera picture, `lean` how far the person leans over in it.
static void person(CGImageRef i, CGRect part, double lean, CGRect r, bool round) {
    CGContextRef c = NSGraphicsContext.currentContext.CGContext;
    CGContextSaveGState(c);
    if (round) CGContextAddEllipseInRect(c, r);
    else CGContextAddRect(c, r);
    CGContextClip(c);
    CGContextTranslateCTM(c, 0, r.origin.y * 2 + r.size.height);
    CGContextScaleCTM(c, 1, -1);
    CGContextSetInterpolationQuality(c, kCGInterpolationHigh);
    CGContextDrawImage(c, r, i);
    CGContextRestoreGState(c);
    double k = r.size.width / part.size.width;
    note(CGRectMake(r.origin.x + (890 + lean - part.origin.x) * k, r.origin.y + (480 - part.origin.y) * k, 170 * k, 120 * k));
}

static void profile(int who, double x, double y, double side) {
    static const CGRect head = { { 660, 220 }, { 600, 600 } };
    static CGImageRef known[PEOPLE];
    if (!known[who % PEOPLE]) known[who % PEOPLE] = filmed(who, 100 + who * 47, head);
    person(known[who % PEOPLE], head, 0, CGRectMake(x, y, side, side), true);
}

static void initials(NSString *s, double x, double y, double side, double size) {
    [[NSColor colorWithRed:0.35 green:0.42 blue:0.75 alpha:1] set];
    [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(x, y, side, side)] fill];
    NSDictionary *look = @{ NSFontAttributeName: [NSFont systemFontOfSize:size weight:NSFontWeightMedium], NSForegroundColorAttributeName: grey(1) };
    NSSize t = [s sizeWithAttributes:look];
    [s drawAtPoint:NSMakePoint(x + (side - t.width) / 2, y + (side - t.height) / 2) withAttributes:look];
}

static void chat(double t, NSDictionary *sans, NSDictionary *bold) {
    static NSString *const names[] = { @"Ana Ruiz", @"Ben Okafor", @"Clara Lind", @"Dev Patel", @"Emma Novak", @"Farid Haddad", @"Greta Holm" };
    static NSString *const said[] = { @"The new build is up. Can somebody look at the numbers before noon?", @"Looks good to me, I left two comments on the second page.", @"Lunch at one? The place at the corner has a table for six.", @"I moved the review to Thursday, everybody is back by then." };
    box(0, 0, W, H, grey(1));
    // Reads up the talk, waits, and flicks back down.
    double up = 700 * along(t, 1.5, 3) - 700 * along(t, 3.6, 3.9);
    view = CGRectMake(300, 24, W - 300, H - 24);
    for (int i = 0; i < 30; i++) {
        double y = 60 + i * 84 - up;
        if (y < -84 || y > H) continue;
        // The last one writes at 4.5 s.
        if (i == 11 && t < 4.5) continue;
        if (i % 5 == 3) initials(@"GH", 324, y, 40, 15);
        else profile(i, 324, y, 40);
        line(names[i % 7], nil, 380, y, bold);
        line(said[i % 4], nil, 380, y + 20, sans);
    }
    box(0, 0, 300, H, grey(0.95));
    view = CGRectMake(0, 24, W, H - 24);
    for (int i = 0; i < 20; i++) {
        profile(i + 1, 16, 60 + i * 40, 24);
        line(names[i % 7], nil, 52, 64 + i * 40, sans);
    }
    if (t >= 5) {
        // A card about one of them opens for a moment.
        box(900, 300, 320, 160, grey(0.98));
        profile(3, 924, 324, 64);
        line(@"Dev Patel", nil, 1008, 340, bold);
    }
}

static double ease(double lo, double hi, double x) { x = along(x, lo, hi); return x * x * (3 - 2 * x); }

static void call(double t, NSDictionary *light) {
    static const CGRect whole = { { 0, 0 }, { 1920, 1080 } };
    static CGImageRef live[3];
    box(0, 0, W, H, grey(0.1));
    for (int i = 0; i < 4; i++) {
        CGRect r = CGRectMake(56 + i % 2 * 816, 80 + i / 2 * 475, 800, 450);
        // The second leans over, and the third turns the camera off.
        double from = i == 1 ? 43 : 5 * i, at = from + t, lean = 0;
        if (i == 1) lean = 210 * ease(44, 45.4, at);
        if (i < 3 && !(i == 2 && t > 2.5)) {
            if (frame % 2 == 0 || !live[i]) {
                CGImageRelease(live[i]);
                live[i] = filmed(i + 1, (int64_t)(at * PERSON_FPS), whole);
            }
            person(live[i], whole, lean, r, false);
        } else {
            box(r.origin.x, r.origin.y, r.size.width, r.size.height, grey(0.2));
            initials(@"CL", CGRectGetMidX(r) - 50, CGRectGetMidY(r) - 50, 100, 40);
        }
        line(i == 3 ? @"Ana Ruiz" : @"Guest", nil, r.origin.x + 12, CGRectGetMaxY(r) - 26, light);
    }
}

static void people(double t, NSDictionary *mono, NSDictionary *sans) {
    NSDictionary *bold = @{ NSFontAttributeName: [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold], NSForegroundColorAttributeName: grey(0.1) };
    if (t < 6) chat(t, sans, bold);
    else if (t < 9.5) call(t - 6, @{ NSFontAttributeName: [NSFont systemFontOfSize:13], NSForegroundColorAttributeName: grey(1) });
    else {
        box(0, 0, W, H, grey(0.93));
        for (int i = 0; i < 30; i++) line(@"The quick brown fox jumps over the lazy dog, again and again, and nobody minds.", nil, 80 + i % 3 * 30, 60 + i * 34, sans);
        if (t < 11.5) {
            // Three in a photo, dragged with no word on it.
            static const CGRect half = { { 480, 120 }, { 960, 960 } };
            static CGImageRef sat[3];
            double x = 500 + 400 * along(t, 10, 10.8), y = 300 + 200 * along(t, 10, 10.8);
            for (int i = 0; i < 3; i++) {
                if (!sat[i]) sat[i] = filmed(i, 400 + i * 60, half);
                person(sat[i], half, 0, CGRectMake(x + i * 200, y, 200, 200), false);
            }
        } else {
            // Colourful, and nobody.
            for (int i = 0; i < 12; i++) box(800 + i * 60, 700 - 40 * (i * 7 % 11), 44, 40 * (i * 7 % 11), [NSColor colorWithHue:i / 12.0 saturation:0.6 brightness:0.9 alpha:1]);
            for (int i = 0; i < 6; i++) initials(@"AB", 800 + i * 60, 800, 40, 15);
            [[[NSGradient alloc] initWithStartingColor:[NSColor colorWithRed:0.95 green:0.7 blue:0.5 alpha:1] endingColor:[NSColor colorWithRed:0.5 green:0.3 blue:0.6 alpha:1]] drawInRect:NSMakeRect(1200, 780, 400, 240) angle:60];
        }
    }
}

// One person in a call beside a page that goes on. They look away from second 1.5 to 6 and from 7 on. Their window is
// dragged from 8 to 8.6 and closes at 10.5, before a colourful desktop.
static void turning(double t, NSDictionary *sans) {
    static const CGRect whole = { { 0, 0 }, { 1920, 1080 } };
    static CGImageRef live;
    [[[NSGradient alloc] initWithStartingColor:[NSColor colorWithRed:0.95 green:0.7 blue:0.5 alpha:1] endingColor:[NSColor colorWithRed:0.3 green:0.3 blue:0.7 alpha:1]] drawInRect:NSMakeRect(0, 0, W, H) angle:60];
    if (t < 10.5) {
        CGRect r = CGRectMake(120 + 260 * along(t, 8, 8.6), 120 + 300 * along(t, 8, 8.6), 800, 450);
        if (frame % 2 == 0) CGImageRelease(live), live = filmed(1, 60 + (int64_t)(t * PERSON_FPS), whole);
        person(live, whole, 0, r, false);
        double k = r.size.width / whole.size.width;
        if ((t > 1.5 && t < 6) || t > 7) for (int i = 0; i < 12; i++) {
            // The back of a head, with hair that moves a little.
            [[NSColor colorWithRed:0.24 + 0.02 * (i % 3) green:0.15 + 0.01 * (i % 4) blue:0.1 alpha:1] set];
            [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(r.origin.x + (790 + i * 14 + 6 * sin(t * 3 + i)) * k, r.origin.y + (320 + i * 6) * k, (370 - i * 28) * k, (440 - i * 20) * k)] fill];
        }
    }
    box(1240, 100, 420, 900, grey(1));
    for (int i = 0; i < 30; i++) line([NSString stringWithFormat:@"Line %d of what is said", i + (int)(t * 3)], nil, 1260, 120 + i * 28, sans);
}

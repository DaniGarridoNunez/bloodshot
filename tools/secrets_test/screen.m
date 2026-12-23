// Draws a recording of a screen with secrets on it: typed, scrolled past, in a field, in a window that is
// dragged. All of them are made up. Beside it goes `truth.txt`: picture, x0, y0, x1, y1 for each part of a
// secret that can be seen, 0..1 of the picture. With `faces` and `turns` it draws people and notes where their faces are.
//   screen <folder.bloodshot> <pixels per point> <secrets, faces or turns> <seconds>
#import <AVFoundation/AVFoundation.h>
#import <AppKit/AppKit.h>

enum { W = 1728, H = 1117, FPS = 60 };

static FILE *truth;
static int frame;
static CGRect view; // What scrolls ends here.

static NSColor *grey(double w) { return [NSColor colorWithWhite:w alpha:1]; }

// Once in some ten thousand times macOS has no font, and has it when it is asked again.
static NSFont *font(double size, NSFontWeight weight, bool mono) {
    NSFont *f = nil;
    while (!f) f = mono ? [NSFont monospacedSystemFontOfSize:size weight:weight] : [NSFont systemFontOfSize:size weight:weight];
    return f;
}

static void box(double x, double y, double w, double h, NSColor *c) { [c set]; NSRectFill(NSMakeRect(x, y, w, h)); }

static void note(CGRect at) {
    CGRect seen = CGRectIntersection(at, view);
    if (seen.size.height > 1) fprintf(truth, "%d %f %f %f %f\n", frame, seen.origin.x / W, seen.origin.y / H, CGRectGetMaxX(seen) / W, CGRectGetMaxY(seen) / H);
}

// Draws `text` and notes where `secret` lies in it, or the beginning of it while it is typed.
static void line(NSString *text, NSString *secret, double x, double y, NSDictionary *look) {
    [text drawAtPoint:NSMakePoint(x, y) withAttributes:look];
    if (!secret) return;
    NSRange r = [text rangeOfString:secret];
    if (!r.length) return;
    double x0 = x + [[text substringToIndex:r.location] sizeWithAttributes:look].width, x1 = x + [[text substringToIndex:NSMaxRange(r)] sizeWithAttributes:look].width;
    // Between the top of a capital and the line that letters stand on, a pixel in from the outermost ones.
    NSFont *f = look[NSFontAttributeName];
    double base = y + f.ascender;
    note(CGRectMake(x0 + 1, base - f.capHeight, x1 - x0 - 2, f.capHeight));
}

static double along(double t, double a, double b) { return fmin(fmax((t - a) / (b - a), 0), 1); }

static NSString *const key = @"sk-proj-Zk3vQ9xT7bLm2RwYc8HnJ4sDf6GpA1eU5iOoKqWx";

// An editor in dark colours, `up` points down its file.
static void code(double up, NSDictionary *mono, NSString *typed) {
    static NSString *const lines[] = {
        @"import { createClient } from '@supabase/supabase-js'", @"", @"export async function load(id: string) {", @"  const rows = await db.from('orders').select('*').eq('id', id)",
        @"  if (rows.error) throw new Error(rows.error.message)", @"  return rows.data.map(row => ({ ...row, total: row.count * row.price }))", @"}", @"",
        @"// Retries twice, then gives up. See the notes in docs/retry.md.", @"for (let i = 0; i < 3; i++) await attempt(i, { timeout: 2500 })" };
    static NSString *const secrets[][2] = {
        { @"AWS_ACCESS_KEY_ID=AKIAQ7RT2MXN4LPZ6WVB", @"AKIAQ7RT2MXN4LPZ6WVB" }, { @"  mail: 'jane.doe@example.com',", @"jane.doe@example.com" },
        { @"export GITHUB_TOKEN=ghp_9aBcD3eFgH1iJkL5mNoP7qRsT2uVwX4yZ0aB", @"ghp_9aBcD3eFgH1iJkL5mNoP7qRsT2uVwX4yZ0aB" }, { @"// card 4242 4242 4242 4242", @"4242 4242 4242 4242" },
        { @"db_password: hunter2!x", @"hunter2!x" }, { @"call +34 612 345 678 when it is down", @"+34 612 345 678" } };
    box(0, 0, W, H, grey(0.12));
    box(0, 0, 260, H, grey(0.16));
    for (int i = 0; i < 28; i++) line([NSString stringWithFormat:@"chapter%d.ts", i], nil, 24, 80 + i * 24, mono);
    for (int i = 0; i < 160; i++) {
        double y = 60 + i * 20 - up;
        if (y < 20 || y > H) continue;
        line([NSString stringWithFormat:@"%3d", i + 1], nil, 280, y, mono);
        if (i == 12) line([@"OPENAI_API_KEY=" stringByAppendingString:typed], typed.length ? typed : nil, 330, y, mono);
        else if (i % 11 == 7 && i > 20) line(secrets[i / 11 % 6][0], secrets[i / 11 % 6][1], 330, y, mono);
        else line(lines[i % 10], nil, 330, y, mono);
    }
}

#include "people.h"

static void picture(double t, char film) {
    NSDictionary *mono = @{ NSFontAttributeName: font(12, NSFontWeightRegular, true), NSForegroundColorAttributeName: grey(0.85) };
    NSDictionary *sans = @{ NSFontAttributeName: font(13, NSFontWeightRegular, false), NSForegroundColorAttributeName: grey(0.1) };
    view = CGRectMake(0, 24, W, H - 24);
    if (film == 'f') people(t, mono, sans);
    else if (film == 't') turning(t, sans);
    else if (t < 8.5) {
        NSString *typed = [key substringToIndex:(NSUInteger)(key.length * along(t, 1, 3.5))];
        // Reads down the file, waits, and flicks back up.
        code(1500 * along(t, 4, 6.5) - 1500 * along(t, 7, 7.3), mono, typed);
        if (fmod(t, 1) < 0.5) box(330 + 7.22 * (15 + typed.length), 300 - 1500 * along(t, 4, 6.5) + 1500 * along(t, 7, 7.3), 2, 16, grey(0.9));
    } else {
        box(0, 0, W, H, grey(0.93));
        for (int i = 0; i < 30 && t < 13; i++) line(@"The quick brown fox jumps over the lazy dog, again and again, and nobody minds.", nil, 80 + i % 3 * 30, 60 + i * 34, sans);
        double x = 500 + 400 * along(t, 10.5, 11.5), y = 300 + 200 * along(t, 10.5, 11.5);
        if (t < 13) {
            box(x, y, 420, 260, grey(1));
            line(@"Sign in to Example", nil, x + 30, y + 24, sans);
            line(@"Email", nil, x + 30, y + 64, sans);
            line(@"jane.doe@example.com", @"jane.doe@example.com", x + 36, y + 86, sans);
            line(@"Password", nil, x + 30, y + 130, sans);
            // The reader tears it in this font: "hunter2 1 x".
            line(@"🔑", nil, x + 32, y + 152, sans);
            line(@"hunter2!x", @"hunter2!x", x + 55, y + 152, @{ NSFontAttributeName: font(13, NSFontWeightRegular, true), NSForegroundColorAttributeName: grey(0.1) });
            line(@"Continue", nil, x + 180, y + 210, sans);
        }
    }
    view = CGRectMake(0, 0, W, H);
    box(0, 0, W, 24, grey(0.98));
    line(@"Editor   File   Edit   View   Window   Help", nil, 60, 4, sans);
    line([NSString stringWithFormat:@"Wed 23 Dec  10:15:%02d", (int)t], nil, 1540, 4, sans);
}

int main(int n, char **argv) { @autoreleasepool {
    NSString *folder = @(argv[1]);
    double scale = atof(argv[2]);
    int seconds = atoi(argv[4]);
    int w = W * scale, h = (int)(H * scale) / 2 * 2;
    truth = fopen([folder stringByAppendingPathComponent:@"truth.txt"].fileSystemRepresentation, "w");
    AVAssetWriter *writer = [AVAssetWriter assetWriterWithURL:[NSURL fileURLWithPath:[folder stringByAppendingPathComponent:@"screen.mov"]] fileType:AVFileTypeQuickTimeMovie error:NULL];
    // About what the recorder gives it.
    AVAssetWriterInput *in = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:@{ AVVideoCodecKey: AVVideoCodecTypeHEVC, AVVideoWidthKey: @(w), AVVideoHeightKey: @(h),
        AVVideoCompressionPropertiesKey: @{ AVVideoAverageBitRateKey: @(w * h * 5), AVVideoExpectedSourceFrameRateKey: @(FPS) } }];
    AVAssetWriterInputPixelBufferAdaptor *to = [AVAssetWriterInputPixelBufferAdaptor assetWriterInputPixelBufferAdaptorWithAssetWriterInput:in
        sourcePixelBufferAttributes:@{ (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA), (id)kCVPixelBufferWidthKey: @(w), (id)kCVPixelBufferHeightKey: @(h) }];
    [writer addInput:in];
    [writer startWriting];
    [writer startSessionAtSourceTime:kCMTimeZero];
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    for (frame = 0; frame < seconds * FPS; frame++) @autoreleasepool {
        while (!in.readyForMoreMediaData) usleep(500);
        CVPixelBufferRef p;
        CVPixelBufferPoolCreatePixelBuffer(NULL, to.pixelBufferPool, &p);
        CVPixelBufferLockBaseAddress(p, 0);
        CGContextRef c = CGBitmapContextCreate(CVPixelBufferGetBaseAddress(p), w, h, 8, CVPixelBufferGetBytesPerRow(p), space, (uint32_t)kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
        CGContextTranslateCTM(c, 0, h);
        CGContextScaleCTM(c, scale, -scale);
        NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:c flipped:YES];
        picture(frame / (double)FPS, *argv[3]);
        CGContextRelease(c);
        CVPixelBufferUnlockBaseAddress(p, 0);
        [to appendPixelBuffer:p withPresentationTime:CMTimeMake(frame, FPS)];
        CVPixelBufferRelease(p);
    }
    [in markAsFinished];
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    [writer finishWritingWithCompletionHandler:^{ dispatch_semaphore_signal(done); }];
    dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
    fclose(truth);
    return writer.status != AVAssetWriterStatusCompleted;
} }

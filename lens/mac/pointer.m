// The pointer: where it is, what it looks like, and what it and the keyboard do.
#import "capture.h"

typedef struct { double t; CGPoint where; uint32_t kind; } Step;

@implementation Pointer {
    NSURL *folder;
    dispatch_queue_t queue;
    void (^poke)(Poke);
    id monitor;

    NSMutableDictionary<NSData *, NSNumber *> *known;
    NSMutableArray<NSURL *> *saved;
    NSMutableString *list;
    dispatch_group_t writing;
    uint32_t last;

    NSData *script; // of `Step`, nil for the real pointer
    size_t told;
    double first;
}

- (instancetype)initWithFolder:(NSURL *)dir queue:(dispatch_queue_t)q poke:(void (^)(Poke))block {
    self = [super init];
    folder = dir, queue = q, poke = block;
    known = NSMutableDictionary.new, saved = NSMutableArray.new, list = NSMutableString.new;
    writing = dispatch_group_create();
    first = INFINITY;
    if (pointer_script) script = read_script(pointer_script);
    else [self listen];
    return self;
}

// Of a key press only the moment is taken. Which key it was is never looked at.
- (void)listen {
    NSEventMask mask = NSEventMaskLeftMouseDown | NSEventMaskLeftMouseUp | NSEventMaskRightMouseDown
        | NSEventMaskRightMouseUp | NSEventMaskScrollWheel | NSEventMaskKeyDown;
    // Global monitors only see other apps, so a click on Vial's own Stop button is not in the take.
    monitor = [NSEvent addGlobalMonitorForEventsMatchingMask:mask handler:^(NSEvent *e) {
        Poke p = {.at = e.timestamp, .where = CGEventGetLocation(e.CGEvent)};
        switch (e.type) {
            case NSEventTypeLeftMouseDown: p.kind = DOWN; break;
            case NSEventTypeLeftMouseUp: p.kind = UP; break;
            case NSEventTypeRightMouseDown: p.kind = DOWN, p.arg = 1; break;
            case NSEventTypeRightMouseUp: p.kind = UP, p.arg = 1; break;
            case NSEventTypeScrollWheel: p.kind = SCROLL; break;
            default:
                if (e.isARepeat) return;
                p.kind = KEY;
        }
        dispatch_async(self->queue, ^{ if (self->poke) self->poke(p); });
    }];
}

static NSData *read_script(NSString *path) {
    NSMutableData *out = NSMutableData.new;
    for (NSString *line in [[NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil] componentsSeparatedByString:@"\n"]) {
        Step s = {0};
        char what[16];
        if (sscanf(line.UTF8String, "%lf %lf %lf %15s", &s.t, &s.where.x, &s.where.y, what) != 4) continue;
        s.kind = (uint32_t)[@[@"move", @"down", @"up", @"scroll", @"key"] indexOfObject:@(what)];
        [out appendBytes:&s length:sizeof s];
    }
    return out;
}

- (void)startAt:(double)at { first = at; }

- (CGPoint)whereAt:(double)now {
    if (!script) {
        CGEventRef e = CGEventCreate(NULL);
        CGPoint p = CGEventGetLocation(e);
        CFRelease(e);
        return p;
    }
    const Step *s = script.bytes;
    size_t n = script.length / sizeof *s;
    double t = now - first;
    for (; told < n && s[told].t <= t; told++)
        if (s[told].kind != MOVE) poke((Poke){.at = first + s[told].t, .where = s[told].where, .kind = s[told].kind});
    if (told == 0) return s[0].where;
    if (told == n) return s[n - 1].where;
    Step a = s[told - 1], b = s[told];
    double k = (t - a.t) / (b.t - a.t);
    return CGPointMake(a.where.x + (b.where.x - a.where.x) * k, a.where.y + (b.where.y - a.where.y) * k);
}

- (uint32_t)shape {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    // Deprecated in favour of a stream that draws the pointer itself, which is what Vial must not do.
    NSCursor *now = script ? NSCursor.arrowCursor : NSCursor.currentSystemCursor;
#pragma clang diagnostic pop
    if (now) last = [self shapeOf:now];
    return last;
}

- (uint32_t)shapeOf:(NSCursor *)cursor {
    NSImage *image = cursor.image;
    NSBitmapImageRep *least = nil, *most = nil;
    for (NSBitmapImageRep *r in image.representations) {
        if (!least || r.pixelsWide < least.pixelsWide) least = r;
        if (!most || r.pixelsWide > most.pixelsWide) most = r;
    }
    // Every call hands out a new object, so the smallest picture itself is the key.
    struct { NSPoint hot; NSSize size; } where = {cursor.hotSpot, image.size};
    NSMutableData *key = [NSMutableData dataWithBytes:&where length:sizeof where];
    for (NSInteger y = 0; y < least.pixelsHigh; y++)
        [key appendBytes:least.bitmapData + y * least.bytesPerRow length:least.pixelsWide * least.bitsPerPixel / 8];
    NSNumber *index = known[key];
    if (index) return index.unsignedIntValue;

    uint32_t n = (uint32_t)known.count;
    known[key] = @(n);
    [list appendFormat:@"%u %g %g %g %g\n", n, where.hot.x, where.hot.y, where.size.width, where.size.height];
    [self write:[NSString stringWithFormat:@"cursor-%u.png", n] data:^{ return [most representationUsingType:NSBitmapImageFileTypePNG properties:@{}]; }];
    [list writeToURL:[folder URLByAppendingPathComponent:@"cursors.txt"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
    return n;
}

- (void)write:(NSString *)name data:(NSData * (^)(void))data {
    NSURL *file = [folder URLByAppendingPathComponent:name];
    [saved addObject:file];
    dispatch_group_async(writing, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ [data() writeToURL:file atomically:NO]; });
}

- (NSArray<NSURL *> *)files { return [saved arrayByAddingObject:[folder URLByAppendingPathComponent:@"cursors.txt"]]; }

- (void)stop:(void (^)(void))done {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self->monitor) [NSEvent removeMonitor:self->monitor];
    });
    dispatch_group_notify(writing, queue, ^{
        self->poke = nil; // it holds on to the recorder, which holds on to this
        done();
    });
}

@end

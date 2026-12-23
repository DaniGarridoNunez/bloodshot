// One recording: picture, sound, camera, pointer and events, on one queue and one clock.
#import "movie.h"
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#import <os/lock.h>

// Both are the player's. Its compose.h cannot be read beside capture.h: they name different things alike.
dispatch_queue_t loading(void);
void warm_up(void);

// Host seconds left out of the take. `b` is INFINITY while it lasts. The stop is a gap that never ends.
typedef struct { double a, b; } Gap;

@interface Recorder : NSObject <SCStreamOutput, SCStreamDelegate>
@end

@implementation Recorder {
    Capture what;
    NSURL *folder;
    dispatch_queue_t queue; // owns everything down to `lock`

    SCStream *stream;
    StandIn *stand_in;
    Phone *phone;
    dispatch_source_t timer;
    NSMutableArray<Movie *> *movies; // the files that were made
    Movie *screen, *face;
    Sound *system, *mic;
    CVPixelBufferRef newest;
    double newest_at; // on the host clock
    bool behind; // the newest picture is not in the file
    double face_start;

    double start; // host time of take second 0, INFINITY before the first picture
    NSMutableData *gaps;
    bool ending, discard;
    NSString *trouble;
    id awake; // keeps the display on
    id away; // hears when the Mac is locked
    bool locked; // before the first picture. Guarded by `lock`
    bool spoken; // the microphone gave something

    Pointer *pointer; // nil for a phone
    CGPoint seen_at;
    Event seen; // what the last tick saw
    double told; // time of the last MOVE
    uint64_t ticks;
    CGRect target;  // global points
    CGRect content; // where the target lies in the picture, 0..1
    NSMutableData *pending;
    FILE *log; // the events once more, for when Bloodshot dies

    os_unfair_lock lock;
    Rec state;
    double base; // host time - base = elapsed, while rolling
    NSMutableData *events;
}

// A test cannot lock the Mac, so with BLOODSHOT_FAKE it is told within the program.
static NSNotificationCenter *locks(void) { return fake_devices ? NSNotificationCenter.defaultCenter : NSDistributedNotificationCenter.defaultCenter; }

- (instancetype)initWith:(Capture)c folder:(NSURL *)dir {
    self = [super init];
    what = c, folder = dir;
    lock = OS_UNFAIR_LOCK_INIT;
    queue = dispatch_queue_create("lens.record", dispatch_queue_attr_make_with_qos_class(
        DISPATCH_QUEUE_SERIAL_WITH_AUTORELEASE_POOL, QOS_CLASS_USER_INTERACTIVE, 0));
    start = INFINITY, content = CGRectMake(0, 0, 1, 1), seen.x = NAN;
    movies = NSMutableArray.new, gaps = NSMutableData.new, pending = NSMutableData.new, events = NSMutableData.new;
    state.phase = STARTING;
    if (what.kind != PHONE) pointer = [[Pointer alloc] initWithFolder:dir queue:queue poke:^(Poke p) { [self poke:p]; }];
    if (what.kind == PHONE) dispatch_async(queue, ^{ [self openPhone]; });
    else if (screen_movie) dispatch_async(queue, ^{ [self openStandIn]; });
    else [SCShareableContent getShareableContentExcludingDesktopWindows:NO onScreenWindowsOnly:NO
                                                 completionHandler:^(SCShareableContent *all, NSError *error) {
        dispatch_async(self->queue, ^{ [self open:all error:error]; });
    }];
    // Nobody wants the lock screen in a video. It stays paused after that, so nothing is recorded unasked.
    __weak Recorder *me = self;
    away = [locks() addObserverForName:@"com.apple.screenIsLocked" object:nil queue:nil usingBlock:^(NSNotification *n) { [me lockedNow]; }];
    if (!screen_movie && what.kind != PHONE) locked = [CFBridgingRelease(CGSessionCopyCurrentDictionary())[@"CGSSessionScreenIsLocked"] boolValue];
    // A phone may first have to be unlocked by hand.
    if (what.kind != PHONE) dispatch_after(dispatch_time(0, 6 * NSEC_PER_SEC), queue, ^{
        if (self->start == INFINITY) [self endAt:0 because:@"No picture arrived. Is the window minimised, or the display asleep?"];
    });
    return self;
}

- (void)dealloc {
    CVPixelBufferRelease(newest);
    if (log) fclose(log);
}

// Setting up

static NSString *explain(NSError *e) {
    if ([e.domain isEqual:SCStreamErrorDomain] && e.code == SCStreamErrorUserDeclined)
        return @"Bloodshot may not record the screen. Allow it in System Settings, Privacy & Security, Screen & System Audio Recording.";
    if ([e.domain isEqual:AVFoundationErrorDomain] && e.code == AVErrorDiskFull)
        return @"The disk is full, so the recording ended there.";
    return [@"The recording stopped. " stringByAppendingString:e.localizedDescription];
}

- (SCContentFilter *)filterFrom:(SCShareableContent *)all {
    if (what.kind == WINDOW) {
        for (SCWindow *w in all.windows)
            if (w.windowID == what.id) return [[SCContentFilter alloc] initWithDesktopIndependentWindow:w];
        return nil;
    }
    NSMutableArray *out = NSMutableArray.new;
    for (SCRunningApplication *a in all.applications)
        if (a.processID == getpid() || (what.quiet && [a.bundleIdentifier isEqual:@"com.apple.notificationcenterui"])) [out addObject:a];
    NSMutableArray *icons = NSMutableArray.new;
    for (SCWindow *w in all.windows)
        if (what.bare && w.windowLayer == CGWindowLevelForKey(kCGDesktopIconWindowLevelKey)) [icons addObject:w];
    // An exception from an app that is not left out is left out.
    for (SCDisplay *d in all.displays)
        if (d.displayID == what.id) return [[SCContentFilter alloc] initWithDisplay:d excludingApplications:out exceptingWindows:icons];
    return nil;
}

- (void)open:(SCShareableContent *)all error:(NSError *)error {
    if (ending) return;
    if (error) return [self endAt:0 because:explain(error)];
    SCContentFilter *filter = [self filterFrom:all];
    if (!filter) return [self endAt:0 because:what.kind == WINDOW ? @"That window is no longer open." : @"That display is no longer connected."];

    CGRect part = [self frame:filter.contentRect scale:filter.pointPixelScale];
    SCStreamConfiguration *c = SCStreamConfiguration.new;
    c.width = state.w, c.height = state.h;
    if (what.kind == AREA) c.sourceRect = part;
    // A little under the frame time: asking for all of it loses a frame whenever one comes early.
    c.minimumFrameInterval = CMTimeMakeWithSeconds(0.95 / what.fps, 1000000);
    c.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarFullRange;
    c.colorSpaceName = kCGColorSpaceSRGB;
    c.colorMatrix = kCVImageBufferYCbCrMatrix_ITU_R_709_2;
    c.captureResolution = SCCaptureResolutionBest;
    c.queueDepth = 8;
    c.showsCursor = NO;
    c.ignoreShadowsSingleWindow = YES;
    c.ignoreGlobalClipSingleWindow = YES;
    c.includeChildWindows = NO; // with them the whole picture shrinks to make room when one opens
    c.presenterOverlayPrivacyAlertSetting = SCPresenterOverlayAlertSettingNever;
    c.capturesAudio = what.system;
    c.sampleRate = RATE;
    c.channelCount = 2;
    c.excludesCurrentProcessAudio = YES;

    if (![self openFile]) return;
    stream = [[SCStream alloc] initWithFilter:filter configuration:c delegate:self];
    [stream addStreamOutput:self type:SCStreamOutputTypeScreen sampleHandlerQueue:queue error:nil];
    if (what.system) [stream addStreamOutput:self type:SCStreamOutputTypeAudio sampleHandlerQueue:queue error:nil];
    [stream startCaptureWithCompletionHandler:^(NSError *e) {
        if (e) dispatch_async(self->queue, ^{ [self endAt:0 because:explain(e)]; });
    }];
}

- (void)openStandIn {
    if (ending) return;
    CGRect all = what.kind == WINDOW ? StandIn.window : CGDisplayBounds((CGDirectDisplayID)what.id);
    double scale = StandIn.scale;
    [self frame:all scale:scale];
    if (![self openFile]) return;
    CGRect part = CGRectMake(target.origin.x * scale, target.origin.y * scale, state.w, state.h);
    stand_in = [[StandIn alloc] initWithMovie:screen_movie part:part show:^(CVPixelBufferRef p, double at) { [self picture:p at:at]; }];
    [stand_in startOn:queue];
}

- (void)openPhone {
    if (ending) return;
    phone = [[Phone alloc] initWithId:what.id queue:queue show:^(CVPixelBufferRef p, double at) {
        if (!self->screen && !self->ending) {
            uint32_t w = (uint32_t)CVPixelBufferGetWidth(p), h = (uint32_t)CVPixelBufferGetHeight(p);
            // Nothing says how many pixels a point has. It is 3 on the long iPhones, 2 on an iPad.
            [self width:w height:h scale:MAX(w, h) > 1.9 * MIN(w, h) ? 3 : 2];
            self->target = CGRectMake(0, 0, 1, 1);
            if (![self openFile]) return;
        }
        [self picture:p at:at];
    } hear:^(const float *const *planes, size_t n, double at) {
        if (self->system) [self hear:planes channels:2 count:n at:at to:self->system];
    } gone:^(NSString *why) { [self endAt:host_now() because:why]; }];
}

// Fixes the size of the picture and where it lies on the screen. Returns the part of `all` to record,
// in points from its top left.
- (CGRect)frame:(CGRect)all scale:(double)scale {
    CGRect part = {CGPointZero, all.size};
    if (what.kind == AREA) // on whole pixels, or every edge in it would be blurred
        part = CGRectMake(floor(what.x * scale) / scale, floor(what.y * scale) / scale, what.w, what.h);
    // 4:2:0 needs even sizes. One black row more beats scaling every pixel.
    uint32_t w = (uint32_t)ceil(part.size.width * scale / 2) * 2, h = (uint32_t)ceil(part.size.height * scale / 2) * 2;
    part.size = CGSizeMake(w / scale, h / scale);
    target = CGRectOffset(part, all.origin.x, all.origin.y);
    [self width:w height:h scale:scale];
    return part;
}

- (void)width:(uint32_t)w height:(uint32_t)h scale:(double)scale {
    os_unfair_lock_lock(&lock);
    state.w = w, state.h = h, state.scale = scale, state.system = what.system, state.mic = what.mic;
    os_unfair_lock_unlock(&lock);
}

- (NSURL *)file:(NSString *)name { return [folder URLByAppendingPathComponent:name]; }

- (bool)openFile {
    NSMutableArray *sound = NSMutableArray.new;
    if (what.system) [sound addObject:system = [[Sound alloc] initWithChannels:2]];
    if (what.mic) [sound addObject:mic = [[Sound alloc] initWithChannels:1]];
    screen = [[Movie alloc] initWithFile:[self file:@"screen.mov"]
                                   width:state.w height:state.h fps:what.fps screen:true sound:sound];
    log = fopen([self file:@"events.part"].fileSystemRepresentation, "w");
    if (screen.error) [self endAt:0 because:explain(screen.error)];
    else [movies addObject:screen];
    return !screen.error;
}

// Time

// Take seconds at `host`. False when that moment is not in the take.
- (bool)place:(double)host to:(double *)t {
    if (host < start) return false;
    double out = 0;
    const Gap *g = gaps.bytes;
    for (size_t i = 0; i < gaps.length / sizeof *g && host >= g[i].a; i++) {
        if (host < g[i].b) return false;
        out += g[i].b - g[i].a;
    }
    *t = host - start - out;
    return true;
}

- (Gap *)lastGap { return gaps.length ? (Gap *)((char *)gaps.mutableBytes + gaps.length) - 1 : NULL; }

- (void)openGapAt:(double)now {
    if (self.lastGap && self.lastGap->b == INFINITY) return;
    [gaps appendBytes:&(Gap){now, INFINITY} length:sizeof(Gap)];
}

// Main thread. Moves `state` at once, the queue follows.
- (void)pause:(bool)on {
    double now = host_now();
    os_unfair_lock_lock(&lock);
    bool ok = state.phase == (on ? ROLLING : PAUSED);
    if (ok && on) state.phase = PAUSED, state.elapsed = now - base;
    if (ok && !on) state.phase = ROLLING, base = now - state.elapsed;
    os_unfair_lock_unlock(&lock);
    if (ok) dispatch_async(queue, ^{
        if (self->ending) return;
        if (on) return [self openGapAt:now];
        self.lastGap->b = now;
        // The screen may have changed during the pause and then come to rest. What it shows by now can
        // still be on its way, and what it showed during the pause must not be seen.
        self->behind = false;
        dispatch_after(dispatch_time(0, NSEC_PER_SEC / 10), self->queue, ^{ self->behind = true; });
    });
}

- (void)lockedNow {
    os_unfair_lock_lock(&lock);
    locked = true;
    os_unfair_lock_unlock(&lock);
    [self pause:true];
}

- (void)stop:(bool)cancel {
    double now = host_now();
    os_unfair_lock_lock(&lock);
    bool ok = state.phase >= STARTING && state.phase <= FINISHING;
    if (state.phase == ROLLING) state.elapsed = now - base;
    if (ok) state.phase = FINISHING;
    os_unfair_lock_unlock(&lock);
    // The editor comes next. The first time on a Mac its shaders take a fifth of a second, as long as the files.
    if (ok && !cancel) dispatch_async(loading(), ^{ warm_up(); });
    if (ok) dispatch_async(queue, ^{
        self->discard |= cancel;
        [self endAt:now because:nil];
    });
}

// Picture and sound

void with_planes(CMSampleBufferRef b, void (^use)(const float *const *, size_t)) {
    CMBlockBufferRef keep = NULL;
    struct { AudioBufferList list; AudioBuffer more; } all;
    if (CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(b, NULL, &all.list, sizeof all, NULL, NULL, 0, &keep)) return;
    use((const float *[]){all.list.mBuffers[0].mData, all.list.mBuffers[1].mData}, CMSampleBufferGetNumSamples(b));
    CFRelease(keep);
}

// How long a picture can be on its way. The cable of a phone, and what unpacks its pictures, take their time.
- (double)lag { return what.kind == PHONE ? 0.5 : 0.1; }

- (void)stream:(SCStream *)s didOutputSampleBuffer:(CMSampleBufferRef)b ofType:(SCStreamOutputType)type {
    double at = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(b));
    if (type == SCStreamOutputTypeAudio) {
        with_planes(b, ^(const float *const *planes, size_t n) { [self hear:planes channels:2 count:n at:at to:self->system]; });
        return;
    }
    CVPixelBufferRef p = CMSampleBufferGetImageBuffer(b);
    if (!p) return; // nothing changed
    // The pixels are sRGB, but the system tags them with the BT.709 curve.
    CVBufferSetAttachment(p, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_sRGB, kCVAttachmentMode_ShouldPropagate);
    if (what.kind == WINDOW) {
        NSDictionary *info = ((__bridge NSArray *)CMSampleBufferGetSampleAttachmentsArray(b, NO)).firstObject;
        CGRect r;
        CGRectMakeWithDictionaryRepresentation((CFDictionaryRef)info[SCStreamFrameInfoContentRect], &r);
        double scale = state.scale, w = state.w / scale, h = state.h / scale;
        content = CGRectMake(r.origin.x / w, r.origin.y / h, r.size.width / w, r.size.height / h);
    }
    [self picture:p at:at];
}

- (void)picture:(CVPixelBufferRef)p at:(double)at {
    CVPixelBufferRetain(p);
    CVPixelBufferRelease(newest);
    newest = p, newest_at = at;
    if (start == INFINITY && !ending) [self beginAt:at];
    [self show:p at:at];
}

- (void)beginAt:(double)at {
    start = at;
    awake = [NSProcessInfo.processInfo beginActivityWithOptions:NSActivityUserInitiated | NSActivityIdleDisplaySleepDisabled
                                                         reason:@"Recording the screen"];
    os_unfair_lock_lock(&lock);
    bool wait = locked;
    if (state.phase == STARTING) state.phase = wait ? PAUSED : ROLLING;
    base = at;
    os_unfair_lock_unlock(&lock);
    if (wait) [self openGapAt:at];
    [pointer startAt:at];
    timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, DISPATCH_TIMER_STRICT, queue);
    dispatch_source_set_timer(timer, DISPATCH_TIME_NOW, NSEC_PER_SEC / 120, 0);
    dispatch_source_set_event_handler(timer, ^{ [self tick]; });
    dispatch_activate(timer);
}

- (void)show:(CVPixelBufferRef)p at:(double)host {
    double t;
    if (![self place:host to:&t]) return;
    behind = ![screen put:p at:t];
    if (behind) {
        os_unfair_lock_lock(&lock);
        state.dropped = screen.dropped;
        os_unfair_lock_unlock(&lock);
    }
    if (screen.error) [self endAt:host because:explain(screen.error)];
}

// Hands on the parts of a stretch of sound that are in the take.
- (void)hear:(const float *const *)planes channels:(int)channels count:(size_t)n at:(double)at to:(Sound *)sound {
    double end = at + (double)n / RATE;
    const Gap *g = gaps.bytes, *last = g + gaps.length / sizeof *g;
    for (double a = MAX(at, start); a < end;) {
        while (g < last && g->b <= a) g++;
        if (g < last && g->a <= a) { a = g->b; continue; }
        double b = g < last ? MIN(end, g->a) : end, t;
        size_t from = MIN(n, (size_t)llround((a - at) * RATE)), to = MIN(n, (size_t)llround((b - at) * RATE));
        [self place:a to:&t];
        const float *part[2];
        for (int c = 0; c < channels; c++) part[c] = planes[c] + from;
        [sound put:part count:to - from at:t];
        a = b;
    }
}

- (void)camera:(CVPixelBufferRef)p at:(double)at {
    if (ending && !face) return;
    uint32_t w = (uint32_t)CVPixelBufferGetWidth(p), h = (uint32_t)CVPixelBufferGetHeight(p);
    if (!face) {
        face = [[Movie alloc] initWithFile:[self file:@"camera.mov"] width:w height:h fps:30 screen:false sound:@[]];
        if (!face.error) [movies addObject:face];
    }
    double t;
    if (![self place:at to:&t]) return;
    if (face.last < 0) {
        face_start = t;
        os_unfair_lock_lock(&lock);
        state.cam_start = t, state.cam_w = w, state.cam_h = h;
        os_unfair_lock_unlock(&lock);
    }
    [face put:p at:t - face_start];
}

- (void)mic:(NSData *)samples at:(double)at {
    spoken = true;
    if (mic) [self hear:(const float *[]){samples.bytes} channels:1 count:samples.length / sizeof(float) at:at to:mic];
}

// Pointer and events

- (void)tick {
    double now = host_now(), t;
    if (![self place:now to:&t]) return;
    // A repeat keeps the file on disk current while the screen rests. It lies a little in the past,
    // so that a fresh picture still on its way comes after it, but never before it was seen.
    if (behind || t - screen.last > 1) [self show:newest at:MAX(now - self.lag, newest_at)];
    // Nothing reaches the disk while one track has nothing to say, as with a microphone that was unplugged.
    if (ticks % 30 == 0) [screen silenceTo:t - 1];
    if (++ticks % 60 == 0 && (what.kind == DISPLAY || what.kind == AREA) && !CGDisplayIsOnline((CGDirectDisplayID)what.id))
        [self endAt:now because:@"The display was disconnected, so the recording ended there."];
    if (pointer) [self follow:now at:t];
    [self publishUpTo:t - 0.1]; // clicks come in late, and what was read once must not change
}

- (void)follow:(double)now at:(double)t {
    CGPoint where = [pointer whereAt:now];
    // Asking where the window is costs 0.1 ms, so a resting pointer asks less often.
    if (!CGPointEqualToPoint(where, seen_at) || ticks % 4 == 0) [self findWindow:now];
    seen_at = where;
    CGPoint p = [self inPicture:where];
    Event e = {.t = t, .x = p.x, .y = p.y, .kind = MOVE, .arg = ticks % 2 ? [pointer shape] : seen.arg};
    if (isnan(seen.x)) e.t = 0;
    if (e.x != seen.x || e.y != seen.y || e.arg != seen.arg) {
        // It rested until the last tick. Without saying so, the line from the last MOVE to this one is a slow drift.
        if (seen.t > told) [self add:seen];
        [self add:e];
        told = e.t;
    }
    seen = e;
}

- (void)findWindow:(double)now {
    if (what.kind != WINDOW || stand_in) return;
    CFArrayRef ids = CFArrayCreate(NULL, (const void *[]){(void *)(uintptr_t)what.id}, 1, NULL);
    NSArray<NSDictionary *> *found = CFBridgingRelease(CGWindowListCreateDescriptionFromArray(ids));
    CFRelease(ids);
    if (!found.count) return [self endAt:now because:@"The window was closed, so the recording ended there."];
    CGRectMakeWithDictionaryRepresentation((CFDictionaryRef)found[0][(id)kCGWindowBounds], &target);
}

- (CGPoint)inPicture:(CGPoint)p {
    return CGPointMake(content.origin.x + (p.x - target.origin.x) / target.size.width * content.size.width,
                       content.origin.y + (p.y - target.origin.y) / target.size.height * content.size.height);
}

- (void)poke:(Poke)p {
    double t;
    if (![self place:p.at to:&t]) return;
    CGPoint at = [self inPicture:p.where];
    [self add:(Event){.t = t, .x = at.x, .y = at.y, .kind = p.kind, .arg = p.arg}];
}

- (void)mark {
    double now = host_now();
    // Nobody points at anything on a phone, so there it is the middle.
    dispatch_async(queue, ^{ [self poke:(Poke){.at = now, .where = self->pointer ? [self->pointer whereAt:now] : CGPointMake(0.5, 0.5), .kind = MARK}]; });
}

- (void)add:(Event)e {
    const Event *all = pending.bytes;
    size_t i = pending.length / sizeof e;
    while (i && all[i - 1].t > e.t) i--;
    [pending replaceBytesInRange:NSMakeRange(i * sizeof e, 0) withBytes:&e length:sizeof e];
}

- (void)publishUpTo:(double)t {
    Event *all = pending.mutableBytes;
    size_t n = 0;
    while (n < pending.length / sizeof *all && all[n].t <= t) n++;
    if (!n) return;
    os_unfair_lock_lock(&lock);
    double last = events.length ? ((const Event *)((const char *)events.bytes + events.length) - 1)->t : 0;
    for (size_t i = 0; i < n; i++) all[i].t = MAX(all[i].t, last);
    [events appendBytes:all length:n * sizeof *all];
    os_unfair_lock_unlock(&lock);
    if (log) fwrite(all, sizeof *all, n, log), fflush(log);
    [pending replaceBytesInRange:NSMakeRange(0, n * sizeof *all) withBytes:NULL length:0];
}

// The end

- (void)stream:(SCStream *)s didStopWithError:(NSError *)e {
    bool asked = e.code == SCStreamErrorUserStopped; // from the system's own menu
    dispatch_async(queue, ^{ [self endAt:host_now() because:asked ? nil : explain(e)]; });
}

- (void)endAt:(double)now because:(NSString *)why {
    if (ending) return;
    ending = true;
    trouble = why;
    [self openGapAt:now];
    os_unfair_lock_lock(&lock);
    if (state.phase == ROLLING) state.elapsed = now - base;
    state.phase = FINISHING;
    os_unfair_lock_unlock(&lock);
    // Sound and camera frames from before the stop are still on their way.
    double wait = discard || start == INFINITY ? 0 : self.lag + 0.05;
    dispatch_after(dispatch_time(0, (int64_t)(wait * NSEC_PER_SEC)), queue, ^{ [self finish]; });
}

- (void)finish {
    if (timer) dispatch_source_cancel(timer);
    if (awake) [NSProcessInfo.processInfo endActivity:awake];
    [locks() removeObserver:away];
    // Each holds on to the recorder, which holds on to it.
    SCStream *last = stream;
    [last stopCaptureWithCompletionHandler:^(NSError *e) { (void)last; }];
    [stand_in stop];
    [phone stop];
    stream = nil, stand_in = nil, phone = nil;
    bool keep = start != INFINITY && !discard;
    double length = 0;
    if (keep) [self place:nextafter(self.lastGap->a, 0) to:&length];
    dispatch_group_t open = dispatch_group_create();
    for (Movie *m in movies) {
        if (!keep || m.last < 0) { [m cancel]; continue; }
        double end = m == face ? length - face_start : length;
        // A camera that was unplugged ends there, and the video goes on without it.
        if (m == face && end - m.last > 1) end = m.last + 1.0 / 30;
        dispatch_group_enter(open);
        [m finishAt:end then:^{ dispatch_group_leave(open); }];
    }
    if (pointer) {
        dispatch_group_enter(open);
        [pointer stop:^{ dispatch_group_leave(open); }];
    }
    dispatch_group_notify(open, queue, ^{ [self finished:length]; });
}

static double playable(Movie *m) { return CMTimeGetSeconds([AVURLAsset assetWithURL:m.file].duration); }

- (void)finished:(double)length {
    [self publishUpTo:INFINITY];
    uint32_t phase = DONE;
    bool empty = !screen || screen.last < 0;
    if (screen.error && !empty && !discard) {
        // The file holds what was written before the trouble, to the last whole second.
        length = playable(screen);
        trouble = trouble ?: explain(screen.error);
    }
    if (empty || !(length > 0)) phase = FAILED;
    if (discard) phase = IDLE;
    // A recording that cannot be read now stays where it is. The next start of Bloodshot tries again.
    if (discard || empty) {
        // The app writes the draft. A folder that holds anything else stays.
        NSArray *ours = [@[[self file:@"events.part"], [self file:@"draft.json"]] arrayByAddingObjectsFromArray:[movies valueForKey:@"file"]];
        for (NSURL *f in [ours arrayByAddingObjectsFromArray:pointer.files ?: @[]])
            [NSFileManager.defaultManager removeItemAtURL:f error:nil];
        rmdir(folder.fileSystemRepresentation);
    }
    if (phase == FAILED && !trouble) trouble = @"The recording was stopped before the first picture arrived.";
    if (trouble && !discard) lens_fail(trouble.UTF8String);
    bool faceless = face.last < 0 || (face.error && !(playable(face) > 0));
    os_unfair_lock_lock(&lock);
    state.elapsed = length;
    if (faceless) state.cam_w = state.cam_h = 0;
    if (!spoken) state.mic = 0;
    state.phase = phase;
    os_unfair_lock_unlock(&lock);
    if (log) fclose(log);
    log = NULL;
    CVPixelBufferRelease(newest);
    newest = NULL;
    [movies removeAllObjects];
    screen = face = nil;
}

// Asked from outside

- (Rec)state {
    os_unfair_lock_lock(&lock);
    Rec r = state;
    if (r.phase == ROLLING) r.elapsed = MAX(0, host_now() - base);
    os_unfair_lock_unlock(&lock);
    return r;
}

- (size_t)eventsFrom:(uint64_t)from to:(Event *)out cap:(size_t)cap {
    os_unfair_lock_lock(&lock);
    size_t all = events.length / sizeof *out, n = from < all ? MIN(cap, all - from) : 0;
    memcpy(out, (const Event *)events.bytes + from, n * sizeof *out);
    os_unfair_lock_unlock(&lock);
    return n;
}

- (void)take:(void (^)(void))work { dispatch_async(queue, work); }

@end

static os_unfair_lock lock = OS_UNFAIR_LOCK_INIT;
static Recorder *recorder;

static Recorder *current(void) {
    os_unfair_lock_lock(&lock);
    Recorder *r = recorder;
    os_unfair_lock_unlock(&lock);
    return r;
}

void rec_camera(CVPixelBufferRef picture, double at) {
    Recorder *r = current();
    if (!r) return;
    CVPixelBufferRetain(picture);
    [r take:^{ [r camera:picture at:at]; CVPixelBufferRelease(picture); }];
}

void rec_mic(const float *samples, size_t n, double at) {
    Recorder *r = current();
    if (!r) return;
    NSData *copy = [NSData dataWithBytes:samples length:n * sizeof *samples];
    [r take:^{ [r mic:copy at:at]; }];
}

void lens_rec_start(const Capture *c, Bytes dir, size_t n) {
    lens_fail("");
    [recorder stop:false];
    // The system lists only apps that have a window, and `filterFrom` can leave out only what is listed.
    // This one is never shown. It stands for every window of ours that opens later.
    static NSWindow *listed;
    if (!listed) listed = [[NSWindow alloc] initWithContentRect:NSZeroRect styleMask:0 backing:NSBackingStoreBuffered defer:NO];
    Recorder *r = [[Recorder alloc] initWith:*c folder:[NSURL fileURLWithPath:text(dir, n) isDirectory:YES]];
    os_unfair_lock_lock(&lock);
    recorder = r;
    os_unfair_lock_unlock(&lock);
}

void lens_rec_pause(bool on) { [recorder pause:on]; }
void lens_rec_stop(void) { [recorder stop:false]; }
void lens_rec_cancel(void) { [recorder stop:true]; }
void lens_rec_mark(void) { [recorder mark]; }

void lens_rec(Rec *out) { *out = recorder ? recorder.state : (Rec){.phase = IDLE}; }
size_t lens_rec_events(uint64_t from, Event *out, size_t cap) { return [recorder eventsFrom:from to:out cap:cap]; }

double lens_film_seconds(Bytes path, size_t n) {
    double s = CMTimeGetSeconds([AVURLAsset assetWithURL:[NSURL fileURLWithPath:text(path, n)]].duration);
    return s > 0 ? s : 0;
}

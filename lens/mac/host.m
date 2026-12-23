// Start-up, the error text, permissions and the lists of things to record.
#import "capture.h"
#import <Security/Security.h>
#import <os/lock.h>

bool fake_devices;
static NSArray<NSString *> *fakes;
static double faked_at; // host seconds
NSString *pointer_script, *screen_movie, *camera_movie, *phone_movie;

static os_unfair_lock lock = OS_UNFAIR_LOCK_INIT;
static NSString *why;
static NSArray<NSData *> *targets, *cameras, *mics;
static uint64_t gen;
static bool screen_allowed;
static double screen_checked;

double host_now(void) { return CMTimeGetSeconds(CMClockGetTime(CMClockGetHostTimeClock())); }

// Fills `out` with whole characters and a zero after them.
void put_text(uint8_t *out, size_t cap, NSString *s) {
    memset(out, 0, cap);
    [s getBytes:out maxLength:cap - 1 usedLength:NULL encoding:NSUTF8StringEncoding options:0
          range:NSMakeRange(0, s.length) remainingRange:NULL];
}

void lens_fail(const char *text) {
    NSString *s = @(text);
    os_unfair_lock_lock(&lock);
    why = s;
    os_unfair_lock_unlock(&lock);
}

size_t lens_error(uint8_t *out, size_t cap) {
    os_unfair_lock_lock(&lock);
    NSString *s = why;
    os_unfair_lock_unlock(&lock);
    NSUInteger n = 0;
    [s getBytes:out maxLength:cap usedLength:&n encoding:NSUTF8StringEncoding options:0
          range:NSMakeRange(0, s.length) remainingRange:NULL];
    return n;
}

// The toolkit does not know the pinch. It arrives as a scroll with Option held, 100 points for each
// time it grows by e, which `bloodshot.desk` turns back into the same scale.
static NSEvent *pinch(NSEvent *e) {
    static double owed;
    owed += log1p(e.magnification) * 100;
    int64_t points = (int64_t)owed; // A scroll carries whole points.
    owed -= points;
    if (!points) return nil;
    CGEventRef c = CGEventCreateCopy(e.CGEvent);
    CGEventSetType(c, kCGEventScrollWheel);
    CGEventSetFlags(c, kCGEventFlagMaskAlternate);
    CGEventSetIntegerValueField(c, kCGScrollWheelEventIsContinuous, 1);
    CGEventSetIntegerValueField(c, kCGScrollWheelEventPointDeltaAxis1, points);
    [NSApp postEvent:[NSEvent eventWithCGEvent:c] atStart:YES];
    CFRelease(c);
    return nil;
}

// Nor the right button. Its clicks on the editor, the one window with a title, stay here until the app asks.
// It does so once a turn, and the event has just woken it.
static NSMutableArray<NSValue *> *rights;

static NSEvent *right(NSEvent *e) {
    NSView *all = e.window.contentView;
    if (!(e.window.styleMask & NSWindowStyleMaskTitled)) return e;
    NSPoint p = [all convertPoint:e.locationInWindow fromView:nil];
    [rights addObject:[NSValue valueWithPoint:NSMakePoint(p.x, all.flipped ? p.y : all.bounds.size.height - p.y)]];
    return nil;
}

bool lens_right_click(float *at, size_t n) {
    if (!rights.count) return false;
    NSPoint p = rights[0].pointValue;
    [rights removeObjectAtIndex:0];
    at[0] = p.x, at[1] = p.y;
    return true;
}

// `right=5:600,700` is a press at five seconds, 600 points from the left and 700 from the top.
static void press_right(double x, double y) {
    for (NSWindow *w in NSApp.windows) if (w.visible && w.styleMask & NSWindowStyleMaskTitled) {
        NSPoint at = NSMakePoint(x, w.frame.size.height - y);
        [NSApp postEvent:[NSEvent mouseEventWithType:NSEventTypeRightMouseDown location:at modifierFlags:0 timestamp:NSProcessInfo.processInfo.systemUptime
            windowNumber:w.windowNumber context:nil eventNumber:0 clickCount:1 pressure:1] atStart:NO];
    }
}

void set_fakes(NSString *words) {
    fakes = [words componentsSeparatedByString:@" "];
    fake_devices = words.length > 0;
    faked_at = host_now();
    double from, to, x, y;
    for (NSString *w in fakes) if (sscanf(w.UTF8String, "right=%lf:%lf,%lf", &from, &x, &y) == 3)
        dispatch_after(dispatch_time(0, (int64_t)(from * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ press_right(x, y); });
    for (NSString *w in fakes) if (sscanf(w.UTF8String, "unplug=%lf-%lf", &from, &to) == 2 || sscanf(w.UTF8String, "pull=%lf-%lf", &from, &to) == 2)
        for (int i = 0; i < 2; i++)
            dispatch_after(dispatch_time(0, (int64_t)((i ? to : from) * NSEC_PER_SEC) + 1000000), dispatch_get_main_queue(), ^{ lens_scan(); });
}
bool fake(NSString *word) { return [fakes containsObject:word]; }
bool fake_during(NSString *word) {
    double from, to, now = host_now() - faked_at;
    for (NSString *w in fakes)
        if ([w hasPrefix:word] && sscanf(w.UTF8String + word.length, "=%lf-%lf", &from, &to) == 2) return now >= from && now < to;
    return false;
}

// Bloodshot may see the screen. A program that may not could start Bloodshot with a script and borrow that, so only what
// `scripts/bundle.sh --test` builds obeys the switches. The test tools are other programs, and may see nothing by themselves.
__attribute__((constructor)) static void guard_switches(void) {
    static const char *const names[] = { "BLOODSHOT_FAKE", "BLOODSHOT_POINTER", "BLOODSHOT_SCREEN", "BLOODSHOT_CAMERA", "BLOODSHOT_PHONE", "BLOODSHOT_WORDS", "BLOODSHOT_TRASH", "BLOODSHOT_DRIVE" };
    const char *used = NULL;
    for (size_t i = 0; i < sizeof names / sizeof *names; i++) if (getenv(names[i])) used = names[i];
    if (!used) return;
    @autoreleasepool {
        SecCodeRef me = NULL;
        SecStaticCodeRef file = NULL;
        CFDictionaryRef found = NULL;
        SecCodeCopySelf(kSecCSDefaultFlags, &me);
        if (me) SecCodeCopyStaticCode(me, kSecCSDefaultFlags, &file);
        if (file) SecCodeCopySigningInformation(file, kSecCSSigningInformation, &found);
        NSDictionary *signature = CFBridgingRelease(found);
        NSString *name = signature[(__bridge NSString *)kSecCodeInfoIdentifier];
        bool test = [signature[(__bridge NSString *)kSecCodeInfoPList][@"BloodshotTestSwitches"] boolValue]
            && SecCodeCheckValidity(me, kSecCSDefaultFlags, NULL) == errSecSuccess;
        if (file) CFRelease(file);
        if (me) CFRelease(me);
        if (test || (name && ![name isEqualToString:@"app.bloodshot.Bloodshot"])) return;
    }
    fprintf(stderr, "%s works only in a Bloodshot that scripts/bundle.sh --test has built\n", used);
    _exit(78);
}

void lens_boot(void) {
    [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskMagnify handler:^NSEvent *(NSEvent *e) { return pinch(e); }];
    rights = [NSMutableArray array];
    [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskRightMouseDown handler:^NSEvent *(NSEvent *e) { return right(e); }];
    listen_for_files();
    NSDictionary *env = NSProcessInfo.processInfo.environment;
    set_fakes(env[@"BLOODSHOT_FAKE"]);
    pointer_script = env[@"BLOODSHOT_POINTER"];
    screen_movie = env[@"BLOODSHOT_SCREEN"];
    camera_movie = env[@"BLOODSHOT_CAMERA"];
    phone_movie = env[@"BLOODSHOT_PHONE"];
    screen_allowed = CGPreflightScreenCaptureAccess();
}

// Permissions

static AVMediaType media(uint32_t what) { return what == CAMERA ? AVMediaTypeVideo : AVMediaTypeAudio; }
static NSString *const asked = @"bloodshot.asked.screen";
static uint32_t fake_answer[3]; // to `lens_ask`

uint32_t lens_allowed(uint32_t what) {
    if (fake(@"ask") || fake(@"refuse")) return fake_answer[what];
    if (what == SCREEN && screen_movie) return GRANTED;
    if (what == SCREEN) {
        // Asking the system takes 7 ms, so the answer is a second old at most and never waited for.
        os_unfair_lock_lock(&lock);
        bool ok = screen_allowed, stale = host_now() - screen_checked > 1;
        if (stale) screen_checked = host_now();
        os_unfair_lock_unlock(&lock);
        if (stale) dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            bool now = CGPreflightScreenCaptureAccess();
            os_unfair_lock_lock(&lock);
            screen_allowed = now;
            os_unfair_lock_unlock(&lock);
        });
        // The system does not tell "never asked" from "refused".
        return ok ? GRANTED : [NSUserDefaults.standardUserDefaults boolForKey:asked] ? DENIED : UNKNOWN;
    }
    if (fake_devices) return GRANTED;
    switch ([AVCaptureDevice authorizationStatusForMediaType:media(what)]) {
        case AVAuthorizationStatusAuthorized: return GRANTED;
        case AVAuthorizationStatusNotDetermined: return UNKNOWN;
        default: return DENIED;
    }
}

void lens_ask(uint32_t what) {
    uint32_t now = lens_allowed(what);
    if (now == GRANTED) return;
    if (fake(@"ask") || fake(@"refuse")) {
        dispatch_after(dispatch_time(0, NSEC_PER_SEC), dispatch_get_main_queue(), ^{ fake_answer[what] = fake(@"ask") ? GRANTED : DENIED; });
        return;
    }
    if (now == DENIED) {
        NSString *pane = @[@"ScreenCapture", @"Camera", @"Microphone"][what];
        [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:
            [@"x-apple.systempreferences:com.apple.preference.security?Privacy_" stringByAppendingString:pane]]];
    } else if (what == SCREEN) {
        [NSUserDefaults.standardUserDefaults setBool:YES forKey:asked];
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ CGRequestScreenCaptureAccess(); });
    } else {
        [AVCaptureDevice requestAccessForMediaType:media(what) completionHandler:^(BOOL ok) {}];
    }
}

// Lists

static NSData *target(Target t, NSString *name, NSString *app) {
    put_text(t.name, sizeof t.name, name);
    put_text(t.app, sizeof t.app, app);
    return [NSData dataWithBytes:&t length:sizeof t];
}

static NSArray<NSData *> *list_stand_in(void) {
    CGDirectDisplayID main = CGMainDisplayID();
    CGRect all = CGDisplayBounds(main), w = StandIn.window;
    float scale = StandIn.scale;
    return @[
        target((Target){.id = main, .kind = DISPLAY, .display = main, .w = all.size.width, .h = all.size.height, .scale = scale}, @"Test Display", @""),
        target((Target){.id = 1, .kind = WINDOW, .display = main, .x = w.origin.x, .y = w.origin.y,
                        .w = w.size.width, .h = w.size.height, .scale = scale}, @"Launch plan", @"Stage"),
    ];
}

static NSArray<NSData *> *list_targets(NSDictionary<NSNumber *, NSString *> *names) {
    if (screen_movie) return list_stand_in();
    NSMutableArray *out = NSMutableArray.new;
    CGDirectDisplayID ids[16];
    uint32_t n = 0;
    CGGetActiveDisplayList(16, ids, &n); // the main display comes first
    float scales[16];
    for (uint32_t i = 0; i < n; i++) {
        CGRect r = CGDisplayBounds(ids[i]);
        CGDisplayModeRef mode = CGDisplayCopyDisplayMode(ids[i]);
        scales[i] = (float)CGDisplayModeGetPixelWidth(mode) / CGDisplayModeGetWidth(mode);
        CGDisplayModeRelease(mode);
        [out addObject:target((Target){.id = ids[i], .kind = DISPLAY, .display = ids[i], .x = r.origin.x, .y = r.origin.y,
                                       .w = r.size.width, .h = r.size.height, .scale = scales[i]},
                              names[@(ids[i])] ?: @"Display", @"")];
    }
    NSArray *windows = CFBridgingRelease(CGWindowListCopyWindowInfo(
        kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements, kCGNullWindowID));
    for (NSDictionary *w in windows) { // front to back
        CGRect r;
        CGRectMakeWithDictionaryRepresentation((CFDictionaryRef)w[(id)kCGWindowBounds], &r);
        if ([w[(id)kCGWindowLayer] intValue] != 0 || [w[(id)kCGWindowOwnerPID] intValue] == getpid()
            || [w[(id)kCGWindowAlpha] doubleValue] < 0.1 || [w[(id)kCGWindowSharingState] intValue] == 0
            || r.size.width < 100 || r.size.height < 60) continue;
        uint32_t on = 0;
        double most = -1;
        for (uint32_t i = 0; i < n; i++) {
            CGRect both = CGRectIntersection(r, CGDisplayBounds(ids[i]));
            double area = CGRectIsNull(both) ? 0 : both.size.width * both.size.height;
            if (area > most) most = area, on = i;
        }
        NSString *app = w[(id)kCGWindowOwnerName] ?: @"", *title = w[(id)kCGWindowName];
        [out addObject:target((Target){.id = [w[(id)kCGWindowNumber] unsignedIntValue], .kind = WINDOW, .display = ids[on],
                                       .x = r.origin.x, .y = r.origin.y, .w = r.size.width, .h = r.size.height, .scale = scales[on]},
                              title.length ? title : app, app)];
    }
    return out;
}

static NSArray<NSData *> *list_phones(void) {
    NSMutableArray *out = NSMutableArray.new;
    each_phone(^(uint64_t id, NSString *name) { [out addObject:target((Target){.id = id, .kind = PHONE}, name, @"")]; });
    return out;
}

static NSData *device(NSString *id, NSString *name) {
    Device d;
    put_text(d.id, sizeof d.id, id);
    put_text(d.name, sizeof d.name, name);
    return [NSData dataWithBytes:&d length:sizeof d];
}

static NSArray<NSData *> *list_devices(uint32_t what) {
    NSArray *types = what == CAMERA
        ? @[AVCaptureDeviceTypeBuiltInWideAngleCamera, AVCaptureDeviceTypeExternal, AVCaptureDeviceTypeContinuityCamera]
        : @[AVCaptureDeviceTypeMicrophone];
    NSArray<AVCaptureDevice *> *found = [AVCaptureDeviceDiscoverySession
        discoverySessionWithDeviceTypes:types mediaType:media(what) position:AVCaptureDevicePositionUnspecified].devices;
    NSString *first = [AVCaptureDevice defaultDeviceWithMediaType:media(what)].uniqueID;
    NSMutableArray *out = NSMutableArray.new;
    if (fake(@"alone")) found = @[];
    for (AVCaptureDevice *d in found) {
        NSData *row = device(d.uniqueID, d.localizedName);
        [d.uniqueID isEqual:first] ? [out insertObject:row atIndex:0] : [out addObject:row];
    }
    // Ahead of the real ones, so a test that takes the first never opens a real one.
    if (fake_devices && !fake_during(@"unplug")) [out insertObject:what == CAMERA ? device(@"fake:camera", @"Test Camera") : device(@"fake:mic", @"Test Microphone") atIndex:0];
    return out;
}

void lens_scan(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        queue = dispatch_queue_create("lens.scan", DISPATCH_QUEUE_SERIAL_WITH_AUTORELEASE_POOL);
        for (NSNotificationName name in @[AVCaptureDeviceWasConnectedNotification, AVCaptureDeviceWasDisconnectedNotification,
                                          NSApplicationDidChangeScreenParametersNotification])
            [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:NSOperationQueue.mainQueue
                                                        usingBlock:^(NSNotification *n) { lens_scan(); }];
    });
    NSMutableDictionary *names = NSMutableDictionary.new;
    for (NSScreen *s in NSScreen.screens) names[@(s.CGDirectDisplayID)] = s.localizedName;
    dispatch_async(queue, ^{
        NSArray *t = [list_targets(names) arrayByAddingObjectsFromArray:list_phones()], *c = list_devices(CAMERA), *m = list_devices(MIC);
        os_unfair_lock_lock(&lock);
        targets = t, cameras = c, mics = m;
        gen++;
        os_unfair_lock_unlock(&lock);
        // After the first list, which nobody should wait for. A phone brings a scan of its own.
        static bool allowed;
        if (!allowed) allow_phones();
        allowed = true;
    });
}

uint32_t lens_state(uint32_t what) { return what == CAMERA ? camera_state() : mic_state(); }

uint64_t lens_scan_gen(void) {
    os_unfair_lock_lock(&lock);
    uint64_t g = gen;
    os_unfair_lock_unlock(&lock);
    return g;
}

static size_t copy_rows(NSArray<NSData *> *__strong *list, void *out, size_t size, size_t cap) {
    os_unfair_lock_lock(&lock);
    NSArray<NSData *> *rows = *list;
    os_unfair_lock_unlock(&lock);
    size_t n = MIN(cap, rows.count);
    for (size_t i = 0; i < n; i++) memcpy((char *)out + i * size, rows[i].bytes, size);
    return n;
}

size_t lens_targets(Target *out, size_t cap) { return copy_rows(&targets, out, sizeof *out, cap); }
size_t lens_devices(uint32_t what, Device *out, size_t cap) {
    return copy_rows(what == CAMERA ? &cameras : &mics, out, sizeof *out, cap);
}

bool lens_trash(Bytes path, size_t n) {
    // A check must not fill the Trash of whoever runs it.
    if (getenv("BLOODSHOT_TRASH")) {
        NSString *to = [@(getenv("BLOODSHOT_TRASH")) stringByAppendingPathComponent:text(path, n).lastPathComponent];
        return [NSFileManager.defaultManager moveItemAtPath:text(path, n) toPath:to error:nil];
    }
    return [NSFileManager.defaultManager trashItemAtURL:[NSURL fileURLWithPath:text(path, n)] resultingItemURL:nil error:nil];
}

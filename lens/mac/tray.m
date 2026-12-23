// The menu bar item, and what else the Mac asks of the app as a whole: quit, come back, open a file.
#import "capture.h"
#import <objc/runtime.h>

enum { TRAY_IDLE, TRAY_REC, TRAY_PAUSED };
enum { PICK_NONE, PICK_ICON, PICK_NEW, PICK_OPEN, PICK_QUIT, PICK_FRONT, PICK_FILE };

@interface Tray : NSObject
@end

static uint32_t picked;
static NSString *file;

@implementation Tray {
@public
    NSStatusItem *item;
@private
    NSMenu *menu;
    uint32_t state, seconds;
}

- (instancetype)init {
    self = [super init];
    state = UINT32_MAX;
    item = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    item.button.target = self;
    item.button.action = @selector(clicked:);
    [item.button sendActionOn:NSEventMaskLeftMouseUp | NSEventMaskRightMouseUp];
    item.button.imagePosition = NSImageLeading;
    item.button.font = [NSFont monospacedDigitSystemFontOfSize:NSFont.systemFontSize weight:NSFontWeightMedium];
    menu = NSMenu.new;
    [self entry:@"New Recording" pick:PICK_NEW];
    [self entry:@"Open Recording or Video…" pick:PICK_OPEN];
    [menu addItem:NSMenuItem.separatorItem];
    [self entry:@"Quit Bloodshot" pick:PICK_QUIT];
    return self;
}

- (void)entry:(NSString *)title pick:(uint32_t)pick {
    NSMenuItem *i = [menu addItemWithTitle:title action:@selector(chosen:) keyEquivalent:@""];
    i.target = self;
    i.tag = pick;
}

- (void)chosen:(NSMenuItem *)i { picked = (uint32_t)i.tag; }

- (void)clicked:(id)sender {
    NSEvent *e = NSApp.currentEvent;
    if (e.type != NSEventTypeRightMouseUp && !(e.modifierFlags & NSEventModifierFlagControl)) {
        picked = PICK_ICON;
        return;
    }
    // The menu belongs to the item only while it is open, or a plain click would open it too.
    item.menu = menu;
    [item.button performClick:nil];
    item.menu = nil;
}

// A stoppered bloodshot, tipped, one third full.
static NSImage *bloodshot(void) {
    NSImage *image = [NSImage imageWithSize:NSMakeSize(18, 18) flipped:NO drawingHandler:^BOOL(NSRect r) {
        NSAffineTransform *tip = NSAffineTransform.transform;
        [tip translateXBy:9 yBy:9];
        [tip rotateByDegrees:-30];
        [tip concat];
        NSBezierPath *glass = NSBezierPath.bezierPath;
        [glass moveToPoint:NSMakePoint(-3, 5)];
        [glass lineToPoint:NSMakePoint(-3, -4)];
        [glass appendBezierPathWithArcWithCenter:NSMakePoint(0, -4) radius:3 startAngle:180 endAngle:360];
        [glass lineToPoint:NSMakePoint(3, 5)];
        glass.lineWidth = 1.4;
        [glass stroke];
        NSBezierPath *lip = NSBezierPath.bezierPath;
        [lip moveToPoint:NSMakePoint(-4.3, 5.7)];
        [lip lineToPoint:NSMakePoint(4.3, 5.7)];
        lip.lineWidth = 1.6;
        lip.lineCapStyle = NSLineCapStyleRound;
        [lip stroke];
        NSBezierPath *drop = NSBezierPath.bezierPath;
        [drop moveToPoint:NSMakePoint(-1.4, 0.6)];
        [drop lineToPoint:NSMakePoint(-1.4, -4)];
        [drop appendBezierPathWithArcWithCenter:NSMakePoint(0, -4) radius:1.4 startAngle:180 endAngle:360];
        [drop lineToPoint:NSMakePoint(1.4, -1)];
        [drop closePath];
        [drop fill];
        return YES;
    }];
    image.template = YES;
    image.accessibilityDescription = @"Bloodshot";
    return image;
}

static NSImage *dot(bool paused) {
    NSImage *image = [NSImage imageWithSize:NSMakeSize(14, 18) flipped:NO drawingHandler:^BOOL(NSRect r) {
        [NSColor.systemRedColor set];
        if (paused) {
            for (int x = 2; x <= 8; x += 6) [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(x, 4, 3.5, 10) xRadius:1 yRadius:1] fill];
        } else [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(2, 4, 10, 10)] fill];
        return YES;
    }];
    image.accessibilityDescription = paused ? @"Paused" : @"Recording";
    return image;
}

- (void)show:(uint32_t)to seconds:(uint32_t)s {
    if (to != state) item.button.image = to == TRAY_IDLE ? bloodshot() : dot(to == TRAY_PAUSED);
    if (to != state || s != seconds) item.button.title = to == TRAY_IDLE ? @"" : [NSString stringWithFormat:@"%u:%02u", s / 60, s % 60];
    state = to, seconds = s;
}

@end

// Blood's window layer answers Command Q, the Dock and a logout by closing every window, which would
// lose a recording. Bloodshot hears of it as if Quit was picked, and finishes what it is doing first.
static void quit_picked(id self, SEL _cmd, id sender) { picked = PICK_QUIT; }

static NSApplicationTerminateReply may_quit(id self, SEL _cmd, NSApplication *app) {
    NSAppleEventDescriptor *event = NSAppleEventManager.sharedAppleEventManager.currentAppleEvent;
    Rec rec;
    lens_rec(&rec);
    bool busy = rec.phase >= STARTING && rec.phase <= FINISHING;
    // Nothing should hold up a logout for no reason.
    if (!busy && [event attributeDescriptorForKeyword:kAEQuitReason]) return NSTerminateNow;
    picked = PICK_QUIT;
    return NSTerminateCancel;
}

static BOOL come_back(id self, SEL _cmd, NSApplication *app, BOOL visible) {
    picked = PICK_FRONT;
    return NO;
}

static void answer(NSString *question, IMP with) {
    Method m = class_getInstanceMethod(object_getClass(NSApp.delegate), NSSelectorFromString(question));
    if (m) method_setImplementation(m, with);
}

@interface Opener : NSObject
@end
@implementation Opener
- (void)open:(NSAppleEventDescriptor *)event reply:(NSAppleEventDescriptor *)reply {
    NSURL *url = [[[event paramDescriptorForKeyword:keyDirectObject] descriptorAtIndex:1] coerceToDescriptorType:typeFileURL].fileURLValue;
    if (url) file = url.path, picked = PICK_FILE;
}
@end

// The Finder's question can come before the first window, so this listens from the start.
void listen_for_files(void) {
    static Opener *opener;
    opener = Opener.new;
    [NSNotificationCenter.defaultCenter addObserverForName:NSApplicationWillFinishLaunchingNotification object:nil queue:nil usingBlock:^(NSNotification *n) {
        [NSAppleEventManager.sharedAppleEventManager setEventHandler:opener andSelector:@selector(open:reply:)
                                                       forEventClass:kCoreEventClass andEventID:kAEOpenDocuments];
    }];
}

void lens_tray(uint32_t state, uint32_t seconds) {
    static Tray *tray;
    if (!tray) {
        tray = Tray.new;
        answer(@"applicationShouldTerminate:", (IMP)may_quit);
        answer(@"cmdQuit:", (IMP)quit_picked);
        answer(@"applicationShouldHandleReopen:hasVisibleWindows:", (IMP)come_back);
    }
    [tray show:state seconds:seconds];
}

uint32_t lens_tray_took(void) {
    uint32_t p = picked;
    picked = PICK_NONE;
    return p;
}

size_t lens_tray_file(uint8_t *out, size_t cap) {
    NSUInteger n = 0;
    [file getBytes:out maxLength:cap usedLength:&n encoding:NSUTF8StringEncoding options:0 range:NSMakeRange(0, file.length) remainingRange:NULL];
    return n;
}

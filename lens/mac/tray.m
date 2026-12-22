// The menu bar item, and what the Mac says when Vial should quit.
#import "capture.h"
#import <objc/runtime.h>

enum { TRAY_IDLE, TRAY_REC, TRAY_PAUSED };
enum { PICK_NONE, PICK_ICON, PICK_NEW, PICK_OPEN, PICK_QUIT };

@interface Tray : NSObject
@end

static uint32_t picked;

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
    [self entry:@"Open Recording…" pick:PICK_OPEN];
    [menu addItem:NSMenuItem.separatorItem];
    [self entry:@"Quit Vial" pick:PICK_QUIT];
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

// A stoppered vial, tipped, one third full.
static NSImage *vial(void) {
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
    image.accessibilityDescription = @"Vial";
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
    if (to != state) item.button.image = to == TRAY_IDLE ? vial() : dot(to == TRAY_PAUSED);
    if (to != state || s != seconds) item.button.title = to == TRAY_IDLE ? @"" : [NSString stringWithFormat:@"%u:%02u", s / 60, s % 60];
    state = to, seconds = s;
}

@end

// Blood's window layer answers Command Q, the Dock and a logout by closing every window, which would
// lose a recording. Vial hears of it as if Quit was picked, and finishes what it is doing first.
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

static void take_quit(void) {
    Class c = object_getClass(NSApp.delegate);
    Method asked = class_getInstanceMethod(c, @selector(applicationShouldTerminate:)), key = class_getInstanceMethod(c, NSSelectorFromString(@"cmdQuit:"));
    if (asked) method_setImplementation(asked, (IMP)may_quit);
    if (key) method_setImplementation(key, (IMP)quit_picked);
}

void lens_tray(uint32_t state, uint32_t seconds) {
    static Tray *tray;
    if (!tray) {
        tray = Tray.new;
        take_quit();
    }
    [tray show:state seconds:seconds];
}

uint32_t lens_tray_took(void) {
    uint32_t p = picked;
    picked = PICK_NONE;
    return p;
}

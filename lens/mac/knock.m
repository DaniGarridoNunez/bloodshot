// Lets macOS ask before the countdown and not in the video. Now and then it wants to know again whether an app may go
// on seeing the screen. It asks when a stream starts and lets the stream run meanwhile, so its question would be in the
// first second of the recording. A stream that nobody sees starts first, and what that brings up is waited for.
#import "capture.h"
#import <ScreenCaptureKit/ScreenCaptureKit.h>

enum { CLEAR, UNSURE, ASKING };

// The question stood there 0.1 s after the start of the stream when it came, before macOS had said that it runs.
#define SETTLED 0.4
// A stream that does not start brings up no question. The recording will say what is wrong.
#define HOPELESS 4.0

// The windows in which macOS asks something, whoever it asks for.
static NSSet<NSNumber *> *questions(void) {
    NSMutableSet *out = NSMutableSet.new;
    NSArray *all = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, kCGNullWindowID));
    for (NSDictionary *w in all)
        if ([w[(id)kCGWindowOwnerName] isEqual:@"UserNotificationCenter"]) [out addObject:w[(id)kCGWindowNumber]];
    return out;
}

@interface Knock : NSObject <SCStreamOutput>
@property (atomic) uint32_t answer;
@end

@implementation Knock {
    dispatch_queue_t queue;
    dispatch_source_t timer;
    SCStream *stream;
    NSSet *before; // questions that were there already
    double began, opened;
    bool asked;
}

- (instancetype)init {
    self = [super init];
    self.answer = UNSURE;
    queue = dispatch_queue_create("lens.knock", DISPATCH_QUEUE_SERIAL_WITH_AUTORELEASE_POOL);
    began = host_now(), opened = INFINITY;
    dispatch_async(queue, ^{
        self->before = questions();
        self->timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, self->queue);
        dispatch_source_set_timer(self->timer, DISPATCH_TIME_NOW, NSEC_PER_SEC / 20, NSEC_PER_SEC / 100);
        dispatch_source_set_event_handler(self->timer, ^{ [self look]; });
        dispatch_resume(self->timer);
    });
    [SCShareableContent getShareableContentExcludingDesktopWindows:NO onScreenWindowsOnly:YES completionHandler:^(SCShareableContent *all, NSError *error) {
        dispatch_async(self->queue, ^{ [self open:all.displays.firstObject]; });
    }];
    return self;
}

- (void)open:(SCDisplay *)display {
    if (!display) { [self end]; return; }
    SCStreamConfiguration *c = SCStreamConfiguration.new;
    c.width = c.height = 16;
    c.minimumFrameInterval = CMTimeMake(1, 1);
    c.capturesAudio = YES; // The question is about both.
    c.excludesCurrentProcessAudio = YES;
    stream = [[SCStream alloc] initWithFilter:[[SCContentFilter alloc] initWithDisplay:display excludingWindows:@[]] configuration:c delegate:nil];
    [stream addStreamOutput:self type:SCStreamOutputTypeScreen sampleHandlerQueue:queue error:nil];
    [stream addStreamOutput:self type:SCStreamOutputTypeAudio sampleHandlerQueue:queue error:nil];
    [stream startCaptureWithCompletionHandler:^(NSError *e) {
        dispatch_async(self->queue, ^{ if (e) [self end]; else self->opened = host_now(); });
    }];
}

// Nobody sees it.
- (void)stream:(SCStream *)s didOutputSampleBuffer:(CMSampleBufferRef)b ofType:(SCStreamOutputType)type {}

- (void)look {
    NSMutableSet *now = questions().mutableCopy;
    [now minusSet:before];
    double t = host_now();
    if (now.count) asked = true, self.answer = ASKING;
    else if (asked || t - opened > SETTLED || t - began > HOPELESS) [self end];
}

- (void)end {
    if (!timer) return;
    dispatch_source_cancel(timer);
    timer = nil;
    SCStream *last = stream;
    stream = nil;
    [last stopCaptureWithCompletionHandler:^(NSError *e) { (void)last; }];
    self.answer = CLEAR;
}

@end

static Knock *knock;

void lens_knock(void) {
    if (screen_movie || knock.answer != CLEAR) return;
    knock = [Knock new];
}

uint32_t lens_knocked(void) {
    if (screen_movie) return fake_during(@"question") ? ASKING : CLEAR;
    return knock.answer;
}

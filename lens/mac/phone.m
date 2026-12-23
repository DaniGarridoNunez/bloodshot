// An iPhone or iPad on the cable. macOS shows its screen as a capture device, once a program asks for that.
#import "capture.h"
#import <CoreMediaIO/CMIOHardware.h>
#import <VideoToolbox/VideoToolbox.h>

static NSString *const stand_in_name = @"Test iPhone";

// Stays the same for a device, so that it can be found again the next time.
static uint64_t number(NSString *id) {
    uint64_t h = 0xcbf29ce484222325; // FNV-1a
    for (const char *c = id.UTF8String; *c; c++) h = (h ^ (uint8_t)*c) * 0x100000001b3;
    return h;
}

static NSArray<AVCaptureDevice *> *attached(void) {
    return [AVCaptureDeviceDiscoverySession discoverySessionWithDeviceTypes:@[AVCaptureDeviceTypeExternal]
                                                                  mediaType:AVMediaTypeMuxed position:AVCaptureDevicePositionUnspecified].devices;
}

void allow_phones(void) {
    CMIOObjectPropertyAddress a = {kCMIOHardwarePropertyAllowScreenCaptureDevices, kCMIOObjectPropertyScopeGlobal, kCMIOObjectPropertyElementMain};
    UInt32 yes = 1;
    CMIOObjectSetPropertyData(kCMIOObjectSystemObject, &a, 0, NULL, sizeof yes, &yes);
}

void each_phone(void (^use)(uint64_t id, NSString *name)) {
    if (phone_movie && !fake_during(@"pull")) use(number(stand_in_name), stand_in_name);
    if (!phone_movie && !fake(@"alone")) for (AVCaptureDevice *d in attached()) use(number(d.uniqueID), d.localizedName);
}

@implementation Phone {
    dispatch_queue_t queue; // the owner's. Everything runs on it but opening and closing, which take seconds
    dispatch_queue_t slow;
    void (^show)(CVPixelBufferRef, double);
    void (^hear)(const float *const *, size_t, double);
    void (^gone)(NSString *);
    NSString *name;
    AVCaptureSession *session;
    StandIn *stand_in;
    dispatch_source_t timer;
    size_t w, h; // of the first picture, and of every one that is handed on
    VTPixelTransferSessionRef scaler;
    CVPixelBufferPoolRef pool;
}

- (instancetype)initWithId:(uint64_t)id queue:(dispatch_queue_t)q show:(void (^)(CVPixelBufferRef, double))pictures
                      hear:(void (^)(const float *const *, size_t, double))sound gone:(void (^)(NSString *))end {
    self = [super init];
    queue = q, show = pictures, hear = sound, gone = end;
    slow = dispatch_queue_create("lens.phone", DISPATCH_QUEUE_SERIAL_WITH_AUTORELEASE_POOL);
    if (phone_movie) dispatch_async(queue, ^{ [self openStandIn]; });
    else dispatch_async(slow, ^{ [self open:id]; });
    return self;
}

- (void)dealloc {
    CVPixelBufferPoolRelease(pool);
    if (scaler) CFRelease(scaler);
}

- (void)stop {
    dispatch_async(slow, ^{ [self->session stopRunning]; });
    if (timer) dispatch_source_cancel(timer);
    [stand_in stop];
}

- (void)end:(NSString *)why { dispatch_async(queue, ^{ self->gone(why); }); }

- (void)open:(uint64_t)id {
    // Opening it without permission would bring up the prompt. Only `lens_ask` does that.
    if ([AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeVideo] != AVAuthorizationStatusAuthorized)
        return [self end:@"Bloodshot may not use the camera, and an iPhone or iPad counts as one. Allow it in System Settings, Privacy & Security, Camera."];
    AVCaptureDevice *device;
    for (AVCaptureDevice *d in attached()) if (number(d.uniqueID) == id) device = d;
    if (!device) return [self end:@"That device is no longer connected."];
    name = device.localizedName;
    NSError *error;
    AVCaptureDeviceInput *input = [AVCaptureDeviceInput deviceInputWithDevice:device error:&error];
    if (!input) return [self end:[NSString stringWithFormat:@"%@ could not be opened. %@", name, error.localizedDescription]];
    AVCaptureVideoDataOutput *pictures = AVCaptureVideoDataOutput.new;
    pictures.videoSettings = @{(NSString *)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_420YpCbCr8BiPlanarFullRange)};
    pictures.alwaysDiscardsLateVideoFrames = NO;
    [pictures setSampleBufferDelegate:self queue:queue];
    AVCaptureAudioDataOutput *sound = AVCaptureAudioDataOutput.new;
    sound.audioSettings = @{AVFormatIDKey: @(kAudioFormatLinearPCM), AVSampleRateKey: @RATE, AVNumberOfChannelsKey: @2,
                            AVLinearPCMBitDepthKey: @32, AVLinearPCMIsFloatKey: @YES,
                            AVLinearPCMIsBigEndianKey: @NO, AVLinearPCMIsNonInterleaved: @YES};
    [sound setSampleBufferDelegate:self queue:queue];
    session = AVCaptureSession.new;
    if ([session canAddInput:input]) [session addInput:input];
    for (AVCaptureOutput *o in @[pictures, sound]) if ([session canAddOutput:o]) [session addOutput:o];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(broke:) name:AVCaptureSessionRuntimeErrorNotification object:session];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(pulled:) name:AVCaptureDeviceWasDisconnectedNotification object:device];
    [session startRunning];
}

- (void)pulled:(NSNotification *)n { [self end:[name stringByAppendingString:@" was disconnected, so the recording ended there."]]; }

- (void)broke:(NSNotification *)n {
    NSError *e = n.userInfo[AVCaptureSessionErrorKey];
    if (e.code == AVErrorDeviceWasDisconnected) return [self pulled:n];
    [self end:[NSString stringWithFormat:@"%@ stopped. %@", name, e.localizedDescription]];
}

- (void)captureOutput:(AVCaptureOutput *)output didOutputSampleBuffer:(CMSampleBufferRef)b fromConnection:(AVCaptureConnection *)c {
    double at = CMTimeGetSeconds(CMSyncConvertTime(CMSampleBufferGetPresentationTimeStamp(b), session.synchronizationClock, CMClockGetHostTimeClock()));
    CVPixelBufferRef p = CMSampleBufferGetImageBuffer(b);
    if (p) [self picture:p at:at];
    else with_planes(b, ^(const float *const *planes, size_t n) { self->hear(planes, n, at); });
}

// A phone that sleeps sends black. Its own screen never is all black, there is a clock on it.
static bool dark(CVPixelBufferRef p) {
    CVPixelBufferLockBaseAddress(p, kCVPixelBufferLock_ReadOnly);
    const uint8_t *y = CVPixelBufferGetBaseAddressOfPlane(p, 0);
    size_t row = CVPixelBufferGetBytesPerRowOfPlane(p, 0), across = CVPixelBufferGetWidth(p), down = CVPixelBufferGetHeight(p);
    bool light = false;
    for (size_t j = 0; j < down && !light; j += 4)
        for (size_t i = 0; i < across && !light; i += 4) light = y[j * row + i] > 24;
    CVPixelBufferUnlockBaseAddress(p, kCVPixelBufferLock_ReadOnly);
    return !light;
}

- (void)picture:(CVPixelBufferRef)p at:(double)at {
    if (!w && dark(p)) return;
    if (!w) w = CVPixelBufferGetWidth(p), h = CVPixelBufferGetHeight(p);
    // As with the Mac's own screen, the pixels are sRGB and the tag says BT.709.
    CVBufferSetAttachment(p, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_sRGB, kCVAttachmentMode_ShouldPropagate);
    if (CVPixelBufferGetWidth(p) == w && CVPixelBufferGetHeight(p) == h) return show(p, at);
    p = [self fit:p];
    show(p, at);
    CVPixelBufferRelease(p);
}

// The device was turned. All of its picture goes into the middle of the first one's size.
- (CVPixelBufferRef)fit:(CVPixelBufferRef)p CF_RETURNS_RETAINED {
    if (!scaler) {
        VTPixelTransferSessionCreate(NULL, &scaler);
        VTSessionSetProperty(scaler, kVTPixelTransferPropertyKey_ScalingMode, kVTScalingMode_Letterbox);
        CVPixelBufferPoolCreate(NULL, NULL, (__bridge CFDictionaryRef)@{
            (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_420YpCbCr8BiPlanarFullRange),
            (id)kCVPixelBufferWidthKey: @(w), (id)kCVPixelBufferHeightKey: @(h),
            (id)kCVPixelBufferIOSurfacePropertiesKey: @{},
        }, &pool);
    }
    CVPixelBufferRef out = NULL;
    CVPixelBufferPoolCreatePixelBuffer(NULL, pool, &out);
    CVBufferPropagateAttachments(p, out);
    VTPixelTransferSessionTransferImage(scaler, p, out);
    return out;
}

// Testing

// Plays `phone_movie`, on its side when it is turned, a fifth of a second late as over a cable. It
// beeps with 880 Hz for 100 ms at each whole second of the host clock.
- (void)openStandIn {
    enum { N = 480 };
    __block int turned = -1;
    __block bool pulled = false;
    __block int64_t sent = 0;
    const double begun = host_now();
    timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, DISPATCH_TIMER_STRICT, queue);
    dispatch_source_set_timer(timer, DISPATCH_TIME_NOW, NSEC_PER_SEC / 100, 0);
    dispatch_source_set_event_handler(timer, ^{
        if (pulled) return;
        if ((pulled = fake_during(@"pull"))) {
            self->name = stand_in_name;
            [self->stand_in stop];
            return [self pulled:nil];
        }
        if (turned != fake_during(@"turn")) {
            turned = fake_during(@"turn");
            [self->stand_in stop];
            self->stand_in = [[StandIn alloc] initWithMovie:[phone_movie stringByAppendingString:turned ? @"-wide.mov" : @"-tall.mov"] part:CGRectNull show:^(CVPixelBufferRef p, double at) {
                if (fake_during(@"mum")) return;
                p = fake_during(@"dark") ? black(p) : CVPixelBufferRetain(p);
                dispatch_after(dispatch_time(0, NSEC_PER_SEC / 5), self->queue, ^{ [self picture:p at:at]; CVPixelBufferRelease(p); });
            }];
            [self->stand_in startOn:self->queue];
        }
        for (double t; (t = begun + (double)(sent + N) / RATE) <= host_now() - 0.2; sent += N) {
            float samples[N];
            for (int i = 0; i < N; i++) {
                double at = begun + (double)(sent + i) / RATE, beep = at - floor(at);
                samples[i] = beep < 0.1 ? 0.5 * sin(2 * M_PI * 880 * beep) : 0;
            }
            self->hear((const float *[]){samples, samples}, N, begun + (double)sent / RATE);
        }
    });
    dispatch_activate(timer);
}

static CVPixelBufferRef black(CVPixelBufferRef like) {
    CVPixelBufferRef out = NULL;
    CVPixelBufferCreate(NULL, CVPixelBufferGetWidth(like), CVPixelBufferGetHeight(like), kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, NULL, &out);
    CVPixelBufferLockBaseAddress(out, 0);
    for (int i = 0; i < 2; i++) memset(CVPixelBufferGetBaseAddressOfPlane(out, i), i ? 128 : 0, CVPixelBufferGetBytesPerRowOfPlane(out, i) * CVPixelBufferGetHeightOfPlane(out, i));
    CVPixelBufferUnlockBaseAddress(out, 0);
    return out;
}

@end

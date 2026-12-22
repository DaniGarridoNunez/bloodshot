// The microphone: one session feeds the meter and the recording.
#import "capture.h"
#import <Accelerate/Accelerate.h>

@interface Mic : NSObject <AVCaptureAudioDataOutputSampleBufferDelegate>
@end

@implementation Mic {
@public
    NSString *name;
    _Atomic bool dead; // failed to open, or unplugged
    _Atomic float level;
@private
    dispatch_queue_t queue;
    AVCaptureSession *session;
    dispatch_source_t timer;
}

- (instancetype)initWithName:(NSString *)id {
    self = [super init];
    name = id;
    queue = dispatch_queue_create("lens.mic", dispatch_queue_attr_make_with_qos_class(
        DISPATCH_QUEUE_SERIAL_WITH_AUTORELEASE_POOL, QOS_CLASS_USER_INTERACTIVE, 0));
    dispatch_async(queue, ^{
        if (fake_devices && [id isEqual:@"fake:mic"]) [self openFake];
        else [self openReal];
    });
    return self;
}

- (void)close {
    dispatch_async(queue, ^{
        [self->session stopRunning];
        if (self->timer) dispatch_source_cancel(self->timer);
    });
}

- (void)fail:(NSString *)why {
    dead = true;
    level = 0;
    lens_fail(why.UTF8String);
}

- (void)broke:(NSNotification *)n { [self fail:@"The microphone stopped. Check that it is connected."]; }

- (void)openReal {
    // Opening an input without permission would bring up the prompt. Only `lens_ask` does that.
    if ([AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio] != AVAuthorizationStatusAuthorized)
        return [self fail:@"Vial may not use the microphone. Allow it in System Settings, Privacy & Security, Microphone."];
    AVCaptureDevice *device = [AVCaptureDevice deviceWithUniqueID:name];
    NSError *error;
    AVCaptureDeviceInput *input = device ? [AVCaptureDeviceInput deviceInputWithDevice:device error:&error] : nil;
    if (!input) return [self fail:error ? [@"The microphone could not be opened. " stringByAppendingString:error.localizedDescription]
                                        : @"That microphone is no longer connected."];
    AVCaptureAudioDataOutput *output = AVCaptureAudioDataOutput.new;
    // One channel: a voice on the left input of a stereo interface must not end up in one ear.
    output.audioSettings = @{AVFormatIDKey: @(kAudioFormatLinearPCM), AVSampleRateKey: @RATE, AVNumberOfChannelsKey: @1,
                             AVLinearPCMBitDepthKey: @32, AVLinearPCMIsFloatKey: @YES,
                             AVLinearPCMIsBigEndianKey: @NO, AVLinearPCMIsNonInterleaved: @NO};
    [output setSampleBufferDelegate:self queue:queue];
    session = AVCaptureSession.new;
    [session addInput:input];
    [session addOutput:output];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(broke:) name:AVCaptureSessionRuntimeErrorNotification object:session];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(broke:) name:AVCaptureDeviceWasDisconnectedNotification object:device];
    [session startRunning];
}

- (void)captureOutput:(AVCaptureOutput *)output didOutputSampleBuffer:(CMSampleBufferRef)b fromConnection:(AVCaptureConnection *)c {
    CMTime at = CMSyncConvertTime(CMSampleBufferGetPresentationTimeStamp(b), session.synchronizationClock, CMClockGetHostTimeClock());
    size_t n = CMSampleBufferGetNumSamples(b);
    NSMutableData *samples = [NSMutableData dataWithLength:n * sizeof(float)];
    CMBlockBufferCopyDataBytes(CMSampleBufferGetDataBuffer(b), 0, samples.length, samples.mutableBytes);
    [self sound:samples.bytes count:n at:CMTimeGetSeconds(at)];
}

// 440 Hz for 100 ms at each whole second of the host clock. Like real hardware its own clock is a
// little off, here 0.05 percent fast.
- (void)openFake {
    enum { N = 480 };
    const double rate = RATE * 1.0005, first = host_now();
    __block int64_t sent = 0;
    timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, DISPATCH_TIMER_STRICT, queue);
    dispatch_source_set_timer(timer, DISPATCH_TIME_NOW, NSEC_PER_SEC / 100, 0);
    dispatch_source_set_event_handler(timer, ^{
        while (first + (sent + N) / rate <= host_now()) {
            float samples[N];
            for (int i = 0; i < N; i++) {
                double t = first + (sent + i) / rate, beep = t - floor(t);
                samples[i] = beep < 0.1 ? 0.5 * sin(2 * M_PI * 440 * beep) : 0;
            }
            [self sound:samples count:N at:first + sent / rate];
            sent += N;
        }
    });
    dispatch_activate(timer);
}

- (void)sound:(const float *)samples count:(size_t)n at:(double)at {
    rec_mic(samples, n, at);
    float rms;
    vDSP_rmsqv(samples, 1, &rms, n);
    // -60 dB to 0 dB. It jumps up with the voice and falls back over a third of a second.
    float now = fmaxf(0, fminf(1, 1 + log10f(rms + 1e-9f) / 3));
    level = fmaxf(now, level - 3.0f * n / RATE);
}

@end

static Mic *mic;

void lens_mic_open(Bytes id, size_t n) {
    NSString *name = text(id, n);
    if (mic && !mic->dead && [mic->name isEqual:name]) return;
    [mic close];
    mic = [[Mic alloc] initWithName:name];
}

void lens_mic_close(void) {
    [mic close];
    mic = nil;
}

float lens_mic_level(void) { return mic ? mic->level : 0; }
bool mic_is_open(void) { return mic && !mic->dead; }

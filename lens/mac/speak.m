// Speaking over a video that plays: what the microphone hears goes into `over-<n>.m4a`, whose first sample
// belongs to the picture at which the video began to play.
#import "movie.h"
#import <Accelerate/Accelerate.h>

// Loudness is kept for this many parts of a second.
enum { PEAKS = 50 };

@interface Speech : NSObject
@end

// Belongs to its queue but for what is atomic.
@implementation Speech {
@public
    uint32_t number;
    _Atomic uint32_t phase;
    _Atomic double seconds;    // Of sound so far.
    double from;               // The output second it began at,
    double zero;               // and the host second at which that was seen.
    NSMutableData *peaks;      // Guarded by the object.
@private
    dispatch_queue_t queue;
    AVAssetWriter *writer;
    Sound *sound;
    double end;                // Seconds at which it is over, once somebody said so.
}

- (instancetype)initWithFile:(NSString *)path number:(uint32_t)n from:(double)at zero:(double)host {
    self = [super init];
    number = n, from = at, zero = host, end = INFINITY, phase = ROLLING, peaks = [NSMutableData data];
    queue = dispatch_queue_create("lens.speak", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL_WITH_AUTORELEASE_POOL, QOS_CLASS_USER_INITIATED, 0));
    dispatch_async(queue, ^{
        NSURL *file = [NSURL fileURLWithPath:path];
        // One that nobody wanted in the end may have this name.
        [NSFileManager.defaultManager removeItemAtURL:file error:NULL];
        NSError *error;
        self->sound = [[Sound alloc] initWithChannels:1];
        self->writer = [AVAssetWriter assetWriterWithURL:file fileType:AVFileTypeAppleM4A error:&error];
        self->writer.movieFragmentInterval = CMTimeMake(1, 1); // what is on disk plays even if Vial dies
        [self->writer addInput:self->sound.input];
        if (![self->writer startWriting]) return [self fail:self->writer.error ?: error];
        [self->writer startSessionAtSourceTime:kCMTimeZero];
    });
    return self;
}

- (void)fail:(NSError *)e {
    lens_fail([NSString stringWithFormat:@"What you say cannot be saved. %@", e.localizedDescription ?: @""].UTF8String);
    phase = FAILED;
}

- (void)hear:(NSData *)samples at:(double)at {
    dispatch_async(queue, ^{
        if (self->phase != ROLLING) return;
        const float *v = samples.bytes;
        size_t n = samples.length / sizeof *v;
        double t = at - self->zero;
        // What was heard before the video played.
        size_t early = t < 0 ? MIN(n, (size_t)llround(-t * RATE)) : 0;
        v += early, n -= early, t += (double)early / RATE;
        size_t most = (size_t)fmax(fmin((self->end - t) * RATE, n), 0);
        if (most) {
            [self->sound put:&v count:most at:t];
            [self tell:v count:most at:t];
            self->seconds = t + (double)most / RATE;
        }
        if (self->writer.status == AVAssetWriterStatusFailed) return [self fail:self->writer.error];
        if (t + (double)n / RATE >= self->end) [self close];
    });
}

- (void)tell:(const float *)v count:(size_t)n at:(double)t {
    @synchronized (self) {
        size_t slots = (size_t)((t + (double)n / RATE) * PEAKS) + 1;
        if (peaks.length < slots * sizeof(float)) peaks.length = slots * sizeof(float);
        float *all = peaks.mutableBytes, top;
        vDSP_maxmgv(v, 1, &top, n);
        // As `lens_wave`: ears hear loudness closer to a root than to the amplitude itself.
        for (size_t k = (size_t)(t * PEAKS); k < slots; k++) all[k] = fmaxf(all[k], sqrtf(fminf(top, 1)));
    }
}

// Speaking is over at output second `at`. The last of it is still on its way from the microphone.
- (void)stopAt:(double)at {
    dispatch_async(queue, ^{
        if (self->phase != ROLLING) return;
        self->end = at - self->from;
        if (self->seconds >= self->end) [self close];
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 400 * NSEC_PER_MSEC), queue, ^{ if (self->phase == ROLLING) [self close]; });
}

- (void)close {
    phase = FINISHING;
    [sound silenceTo:llround(end * RATE)];
    seconds = end;
    [writer endSessionAtSourceTime:CMTimeMakeWithSeconds(end, RATE)];
    [sound.input markAsFinished];
    [writer finishWritingWithCompletionHandler:^{
        if (self->writer.status == AVAssetWriterStatusCompleted) self->phase = DONE;
        else [self fail:self->writer.error];
    }];
}

@end

static Speech *speech; // The one that is spoken, or was last.
static Class door(void) { return Speech.class; }

void speak_mic(const float *samples, size_t n, double at) {
    Speech *now;
    @synchronized (door()) { now = speech; }
    if (now && now->phase == ROLLING) [now hear:[NSData dataWithBytes:samples length:n * sizeof *samples] at:at];
}

void lens_speak(uint32_t n, double at, double end) {
    forget_over(n);
    Speech *next = [[Speech alloc] initWithFile:[over_folder() stringByAppendingPathComponent:[NSString stringWithFormat:@"over-%u.m4a", n]] number:n from:at zero:play_unheard(at, end)];
    @synchronized (door()) { speech = next; }
}

void lens_hush(void) {
    if (!speech || speech->phase != ROLLING) return;
    lens_play(false);
    Play p;
    lens_player(&p);
    [speech stopAt:p.at];
}

void lens_spoken(Spoken *out) {
    *out = (Spoken) {};
    if (speech) out->phase = speech->phase, out->seconds = speech->seconds;
}

void forget_speech(void) { if (speech) speech->number = 0; }

size_t speech_wave(uint32_t n, float *out, size_t cap) {
    if (!speech || speech->number != n) return 0;
    @synchronized (speech) {
        size_t have = MIN(cap, speech->peaks.length / sizeof(float));
        memcpy(out, speech->peaks.bytes, have * sizeof(float));
        return have;
    }
}

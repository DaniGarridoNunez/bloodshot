// Speaking over a video that plays: what the microphone hears goes into `over-<n>.m4a`, whose first sample
// belongs to the picture at which the video began to play.
#import "movie.h"
#import <Accelerate/Accelerate.h>

// Loudness is kept for this many parts of a second.
enum { PEAKS = 50 };
// Seconds that wait at most for an encoder or a disk that is busy.
enum { HOLDS = 10 };

@interface Speech : NSObject
@end

// Belongs to its queue but for what is atomic.
@implementation Speech {
@public
    uint32_t number;
    _Atomic uint32_t phase;
    _Atomic double seconds;    // Of sound so far, and once it is over, of what can be read.
    double from;               // The output second it began at,
    double zero;               // and the host second at which that was seen.
    NSMutableData *peaks;      // Guarded by the object.
@private
    dispatch_queue_t queue;
    AVAssetWriter *writer;
    Sound *sound;
    double end;                // Seconds at which it is over.
    double closed;             // The host second at which it was,
    double heard;              // and how much had come from the microphone by then.
    NSMutableArray<NSArray *> *waiting; // Samples that are not written yet, each with its second.
    bool stuck;                // They waited for too long.
}

- (instancetype)initWithFile:(NSString *)path number:(uint32_t)n from:(double)at to:(double)last zero:(double)host {
    self = [super init];
    number = n, from = at, zero = host, end = last - at, phase = ROLLING, peaks = [NSMutableData data], waiting = [NSMutableArray array];
    queue = dispatch_queue_create("lens.speak", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL_WITH_AUTORELEASE_POOL, QOS_CLASS_USER_INITIATED, 0));
    dispatch_async(queue, ^{
        NSURL *file = [NSURL fileURLWithPath:path];
        NSError *error;
        self->sound = [[Sound alloc] initWithChannels:1];
        self->writer = [AVAssetWriter assetWriterWithURL:file fileType:AVFileTypeAppleM4A error:&error];
        self->writer.movieFragmentInterval = CMTimeMake(1, 1); // what is on disk plays even if Vial dies
        [self->writer addInput:self->sound.input];
        // It refuses a file that is there already. That is somebody's voice.
        if (![self->writer startWriting]) return [self fail:(self->writer.error ?: error).localizedDescription];
        [self->writer startSessionAtSourceTime:kCMTimeZero];
    });
    [self closeIn:end];
    return self;
}

- (void)fail:(NSString *)why {
    lens_fail([@"What you say cannot be saved. " stringByAppendingString:why].UTF8String);
    phase = FAILED;
}

// The last of what is said by then is still on its way from the microphone, if it gives anything at all.
- (void)closeIn:(double)wait {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((wait + 0.4) * NSEC_PER_SEC)), queue, ^{ if (self->phase == ROLLING) [self close]; });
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
            [self->waiting addObject:@[ [NSData dataWithBytes:v length:most * sizeof *v], @(t) ]];
            [self tell:v count:most at:t];
            self->seconds = t + (double)most / RATE;
        }
        [self write];
        self->stuck = self->waiting.count && t - [self->waiting[0][1] doubleValue] > HOLDS;
        if (self->stuck) self->end = self->seconds;
        if (self->stuck || self->writer.status == AVAssetWriterStatusFailed || t + (double)n / RATE >= self->end) [self close];
    });
}

- (void)write {
    while (waiting.count && sound.input.readyForMoreMediaData && !fake_during(@"busy")) {
        NSData *samples = waiting[0][0];
        const float *v = samples.bytes;
        [sound put:&v count:samples.length / sizeof *v at:[waiting[0][1] doubleValue]];
        [waiting removeObjectAtIndex:0];
    }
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

// Speaking is over at output second `at`.
- (void)stopAt:(double)at {
    dispatch_async(queue, ^{
        if (self->phase != ROLLING) return;
        self->end = at - self->from;
        if (self->seconds >= self->end) [self close];
    });
    [self closeIn:0];
}

- (void)close {
    phase = FINISHING, closed = host_now(), heard = seconds;
    [self finish];
}

- (void)finish {
    [self write];
    stuck |= host_now() - closed > HOLDS;
    if (waiting.count && writer.status == AVAssetWriterStatusWriting && !stuck)
        return dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_MSEC), queue, ^{ [self finish]; });
    if (waiting.count) end = [waiting[0][1] doubleValue];
    if (writer.status != AVAssetWriterStatusWriting) return [self judge];
    [sound silenceTo:llround(end * RATE)];
    [writer endSessionAtSourceTime:CMTimeMakeWithSeconds(end, RATE)];
    [sound.input markAsFinished];
    [writer finishWritingWithCompletionHandler:^{ dispatch_async(self->queue, ^{ [self judge]; }); }];
}

// Only what can be read again was saved, whatever the writer says.
- (void)judge {
    const double near = 0.1;
    double there = sound_seconds(writer.outputURL);
    seconds = there > end - near ? end : there;
    if (stuck) [self fail:@"The disk does not keep up."];
    else if (writer.error) [self fail:writer.error.localizedDescription];
    else if (there < heard - near) [self fail:@"Its file cannot be read."];
    else phase = DONE;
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
    Speech *next = [[Speech alloc] initWithFile:[over_folder() stringByAppendingPathComponent:[NSString stringWithFormat:@"over-%u.m4a", n]] number:n from:at to:end zero:play_unheard(at, end)];
    @synchronized (door()) { speech = next; }
}

void lens_hush(void) {
    if (!speech || speech->phase != ROLLING) return;
    lens_play(0);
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

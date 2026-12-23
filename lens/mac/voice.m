// The microphone without the room around it, and evened out. Made once in the background and kept beside
// the take as `voice.m4a`.
#import "compose.h"
#import <Accelerate/Accelerate.h>
#import <AudioToolbox/AudioToolbox.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

enum {
    RATE = 48000,
    TICK = RATE / 1000,        // Gain and peaks are kept for each millisecond,
    BEAT = 10,                 // loudness for each hundredth of a second, in ticks,
    BLOCK = 10 * BEAT,         // and the gain for speech is decided ten times a second.
    CHUNK = BLOCK * TICK,      // What is read, cleaned and measured at a time, in samples.
};

// One channel plays from both speakers, so an export at -16 LUFS needs this in the track.
static const double TARGET = -19;
// Of the true peak. A little under -1 dB, for the bits that the encoder of an export adds.
static const float CEILING = 0.875f;

// The microphone as it plays: from second 0, with silence where nothing was recorded.
@interface Tap : NSObject {
@public
    bool torn;                 // The recording could not be read to its end.
}
@end
@implementation Tap {
    AVAssetReader *reader;
    AVAssetReaderAudioMixOutput *output;
    CMSampleBufferRef now;
    size_t used;               // Samples taken from `now`.
}

- (instancetype)initWithTrack:(AVAssetTrack *)track {
    self = [super init];
    AVMutableComposition *all = [AVMutableComposition composition];
    AVMutableCompositionTrack *t = [all addMutableTrackWithMediaType:AVMediaTypeAudio preferredTrackID:kCMPersistentTrackID_Invalid];
    [t insertTimeRange:track.timeRange ofTrack:track atTime:track.timeRange.start error:NULL];
    reader = [AVAssetReader assetReaderWithAsset:all error:NULL];
    output = [AVAssetReaderAudioMixOutput assetReaderAudioMixOutputWithAudioTracks:all.tracks audioSettings:@{
        AVFormatIDKey: @(kAudioFormatLinearPCM), AVSampleRateKey: @(RATE), AVNumberOfChannelsKey: @1, AVLinearPCMBitDepthKey: @32,
        AVLinearPCMIsFloatKey: @YES, AVLinearPCMIsBigEndianKey: @NO, AVLinearPCMIsNonInterleaved: @NO }];
    if (reader) [reader addOutput:output];
    torn = ![reader startReading];
    return self;
}

- (void)dealloc { if (now) CFRelease(now); }

// The next `n` samples, silent after the last.
- (void)pour:(float *)out count:(size_t)n {
    if (torn) return;
    while (n > 0) {
        size_t left = now ? CMSampleBufferGetNumSamples(now) - used : 0;
        if (left == 0) {
            if (now) CFRelease(now);
            now = [output copyNextSampleBuffer];
            used = 0;
            if (now) continue;
            torn = reader.status == AVAssetReaderStatusFailed;
            memset(out, 0, n * sizeof *out);
            return;
        }
        size_t k = MIN(n, left);
        CMBlockBufferCopyDataBytes(CMSampleBufferGetDataBuffer(now), used * sizeof *out, k * sizeof *out, out);
        used += k, out += k, n -= k;
    }
}

@end

// Loudness as in ITU-R BS.1770, of a mean square after its two filters.
static double lufs(double power) { return -0.691 + 10 * log10(power + 1e-12); }

static vDSP_biquad_Setup weighting(void) {
    static const double c[] = { 1.53512485958697, -2.69169619940638, 1.19839281085285, -1.69065929318241, 0.73248077421585,
                                1, -2, 1, -1.99004745483398, 0.99007225036621 };
    return vDSP_biquad_CreateSetup(c, 2);
}

// The integrated loudness of `beats` hundredths of a second: blocks of 0.4 s, without the silent ones
// and those 10 LU under the rest.
static double integrated(const float *power, size_t beats) {
    enum { LONG = 40, HOP = 10 };
    size_t n = beats >= LONG ? (beats - LONG) / HOP + 1 : 0;
    float *block = malloc((n + 1) * sizeof *block);
    for (size_t i = 0; i < n; i++) vDSP_meanv(power + i * HOP, 1, &block[i], LONG);
    double gate = -70, mean = 0;
    for (int pass = 0; pass < 2; pass++) {
        double sum = 0;
        size_t count = 0;
        for (size_t i = 0; i < n; i++) if (lufs(block[i]) > gate) sum += block[i], count++;
        mean = count ? sum / count : 0;
        gate = lufs(mean) - 10;
    }
    free(block);
    return lufs(mean);
}

// Where the speech is loud and where it is quiet, taken back slowly: the gain of each tenth of a second,
// in dB, from the loudness of the speech within a few seconds of it. A pause has the gain of the words
// around it, so nothing swells up in it.
static void even(const float *power, size_t blocks, float *gain) {
    enum { REACH = 50 };       // Five seconds to each side.
    const double width = 15, average = integrated(power, blocks * 10);
    float near[2 * REACH + 1], *loud = malloc(blocks * sizeof *loud), *counts = malloc(blocks * sizeof *counts);
    for (int i = -REACH; i <= REACH; i++) near[i + REACH] = exp(-i * i / (2 * width * width));
    for (size_t i = 0; i < blocks; i++) {
        float mean;
        vDSP_meanv(power + i * 10, 1, &mean, 10);
        counts[i] = lufs(mean) > fmax(average - 20, -60);
        loud[i] = lufs(mean) * counts[i];
    }
    for (size_t i = 0; i < blocks; i++) {
        size_t a = i > REACH ? i - REACH : 0, b = MIN(i + REACH + 1, blocks);
        float sum, weight;
        vDSP_dotpr(loud + a, 1, near + (a + REACH - i), 1, &sum, b - a);
        vDSP_dotpr(counts + a, 1, near + (a + REACH - i), 1, &weight, b - a);
        // Far from any word this is the gain of the whole.
        double local = (sum + 0.5 * average) / (weight + 0.5);
        gain[i] = average < -60 ? 0 : fmin(fmax(TARGET - local, -20), 30);
    }
    free(loud);
    free(counts);
}

// The gain of each tick that keeps `peak * level` under the ceiling: down 5 ms ahead of a peak, and back up
// over a tenth of a second.
static void limit(const float *peak, const float *level, size_t ticks, float *out) {
    enum { AHEAD = 5 };
    float *over = malloc((ticks + 2 * AHEAD) * sizeof *over);
    for (size_t i = 0; i < ticks + 2 * AHEAD; i++) {
        size_t t = MIN(i > AHEAD ? i - AHEAD : 0, ticks - 1);
        over[i] = fmaxf(1, peak[t] * level[t] / CEILING);
    }
    float *held = malloc((ticks + AHEAD) * sizeof *held), last = 1;
    vDSP_vswmax(over, 1, held, 1, ticks, 2 * AHEAD + 1);
    for (size_t i = 0; i < ticks; i++) held[i] = last = fminf(1 / held[i], last + (1 - last) * 0.012f);
    for (size_t i = ticks; i < ticks + AHEAD; i++) held[i] = last;
    // An even slope over the ticks around each, all of which are low enough for it.
    for (size_t i = 0; i < ticks; i++) {
        size_t a = i > AHEAD - 1 ? i - (AHEAD - 1) : 0;
        float mean;
        vDSP_meanv(held + a, 1, &mean, i + AHEAD - a);
        out[i] = mean;
    }
    free(over);
    free(held);
}

// The loudest point of the curve through the samples, between them too. `v` has 8 samples before and
// after the `TICK` it is about.
static float true_peak(const float *v) {
    enum { TAPS = 16 };
    static float between[3][TAPS];
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        for (int p = 0; p < 3; p++) for (int i = 0; i < TAPS; i++) {
            double x = i - (TAPS / 2 - 1) - (p + 1) / 4.0;
            between[p][i] = sin(M_PI * x) / (M_PI * x) * pow(cos(M_PI * x / (TAPS + 1)), 2);
        }
    });
    float top, points[TICK];
    vDSP_maxmgv(v, 1, &top, TICK);
    for (int p = 0; p < 3; p++) {
        float one;
        vDSP_conv(v - (TAPS / 2 - 1), 1, between[p], 1, points, 1, TICK, TAPS);
        vDSP_maxmgv(points, 1, &one, TICK);
        top = fmaxf(top, one);
    }
    return top;
}

@interface Voice ()
@property (atomic) AVAsset *asset; // Tracks do not keep it alive.
@property (atomic) AVAssetTrack *track;
@end

@implementation Voice {
    int folder;                // Held open: the take can get another name, and its old one can go to another take.
    CMPersistentTrackID mic;
    dispatch_group_t work;
    _Atomic uint32_t phase;
    _Atomic float progress;
}

+ (instancetype)of:(AVAssetTrack *)track in:(NSString *)folder {
    // A take that is opened again while its voice is being made gets the one that is on its way.
    static NSMapTable<NSNumber *, Voice *> *known;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ known = [NSMapTable strongToWeakObjectsMapTable]; });
    int fd = open(folder.fileSystemRepresentation, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
    struct stat st;
    if (fd < 0) return nil;
    fstat(fd, &st);
    @synchronized (known) {
        // Nothing else gets this number while a voice holds the folder open.
        Voice *v = [known objectForKey:@(st.st_ino)];
        if (v) {
            close(fd);
            return v;
        }
        v = [[Voice alloc] init];
        v->folder = fd;
        v->mic = track.trackID;
        v->work = dispatch_group_create();
        if (!faccessat(fd, "voice.m4a", R_OK, 0)) [v load];
        [known setObject:v forKey:@(st.st_ino)];
        return v;
    }
}

- (void)dealloc { close(folder); }

// Where the take is, whatever it is called by now.
- (NSString *)place {
    char path[PATH_MAX];
    return fcntl(folder, F_GETPATH, path) == -1 ? nil : @(path);
}

static NSArray<AVAssetTrack *> *heard(AVAsset *asset) {
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    __block NSArray<AVAssetTrack *> *all;
    [asset loadTracksWithMediaType:AVMediaTypeAudio completionHandler:^(NSArray<AVAssetTrack *> *found, NSError *e) {
        all = found;
        dispatch_semaphore_signal(done);
    }];
    dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
    return all;
}

- (bool)load {
    NSString *place = self.place;
    if (!place) return false;
    AVURLAsset *a = [AVURLAsset assetWithURL:[NSURL fileURLWithPath:[place stringByAppendingPathComponent:@"voice.m4a"]]];
    AVAssetTrack *first = heard(a).firstObject;
    self.asset = a;
    self.track = first;
    if (first) phase = DONE;
    return first != nil;
}

- (void)make { if (phase != FAILED) [self again]; }

- (void)again {
    @synchronized (self) {
        if (phase == WORKING || phase == DONE) return;
        phase = WORKING;
        progress = 0;
    }
    dispatch_group_async(work, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *error;
        // On the take's volume, and the system empties it after a crash.
        NSString *place = self.place;
        NSURL *room = place ? [NSFileManager.defaultManager URLForDirectory:NSItemReplacementDirectory inDomain:NSUserDomainMask appropriateForURL:[NSURL fileURLWithPath:place] create:YES error:&error] : nil;
        NSString *made = [room.path stringByAppendingPathComponent:@"voice.m4a"];
        // Once more where the take is by now, if it moved before the recording was open.
        for (bool more = room; more;) {
            error = [self clean:place in:room into:made];
            more = error && ![place isEqual:self.place] && (place = self.place);
        }
        bool ok = room && !error && !renameat(AT_FDCWD, made.fileSystemRepresentation, self->folder, "voice.m4a") && [self load];
        if (room) [NSFileManager.defaultManager removeItemAtURL:room error:NULL];
        if (ok) return;
        lens_fail([NSString stringWithFormat:@"The voice could not be cleaned. %@", error.localizedDescription ?: @""].UTF8String);
        self->phase = FAILED;
    });
}

- (void)wait:(_Atomic bool *)stop {
    while (dispatch_group_wait(work, dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_MSEC)) && !*stop) {}
}

- (Job)job {
    struct stat st;
    return (Job) { .bytes = phase == DONE && !fstatat(folder, "voice.m4a", &st, 0) ? st.st_size : 0, .phase = phase, .progress = phase == DONE ? 1 : progress };
}

// Makes `made` from the take at `place`, with room for its own files in `room`. Returns what went wrong, or nil.
- (NSError *)clean:(NSString *)place in:(NSURL *)room into:(NSString *)made {
    NSError *error, *unread = [NSError errorWithDomain:NSPOSIXErrorDomain code:EIO userInfo:nil];
    AVURLAsset *take = [AVURLAsset assetWithURL:[NSURL fileURLWithPath:[place stringByAppendingPathComponent:@"screen.mov"]]];
    AVAssetTrack *from;
    for (AVAssetTrack *t in heard(take)) if (t.trackID == mic) from = t;
    if (!from) return unread;
    AVAudioFormat *plain = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:RATE channels:1];
    size_t samples = (size_t)ceil(CMTimeGetSeconds(CMTimeRangeGetEnd(from.timeRange)) * RATE), blocks = samples / CHUNK + 1, ticks = blocks * BLOCK;

    // The unit that keeps the voice and drops the rest. Its better model came with macOS 15, before that it
    // stays with the other.
    AVAudioUnitEffect *unit = [[AVAudioUnitEffect alloc] initWithAudioComponentDescription:(AudioComponentDescription) { kAudioUnitType_Effect, kAudioUnitSubType_AUSoundIsolation, kAudioUnitManufacturer_Apple }];
    AudioUnitSetParameter(unit.audioUnit, kAUSoundIsolationParam_WetDryMixPercent, kAudioUnitScope_Global, 0, 100, 0);
    AudioUnitSetParameter(unit.audioUnit, kAUSoundIsolationParam_SoundToIsolate, kAudioUnitScope_Global, 0, 0, 0);
    Tap *tap = [[Tap alloc] initWithTrack:from];
    AVAudioSourceNode *source = [[AVAudioSourceNode alloc] initWithFormat:plain renderBlock:^OSStatus(BOOL *silent, const AudioTimeStamp *t, AVAudioFrameCount n, AudioBufferList *out) {
        [tap pour:out->mBuffers[0].mData count:n];
        return noErr;
    }];
    AVAudioEngine *engine = [AVAudioEngine new];
    [engine attachNode:source];
    [engine attachNode:unit];
    [engine connect:source to:unit format:plain];
    [engine connect:unit to:engine.mainMixerNode format:plain];
    if (![engine enableManualRenderingMode:AVAudioEngineManualRenderingModeOffline format:plain maximumFrameCount:CHUNK error:&error] || ![engine startAndReturnError:&error]) return error;

    // First pass: clean, and measure what comes out.
    AVAudioFile *cleaned = [[AVAudioFile alloc] initForWriting:[room URLByAppendingPathComponent:@"cleaned.caf"] settings:plain.settings error:&error];
    AVAudioPCMBuffer *b = [[AVAudioPCMBuffer alloc] initWithPCMFormat:plain frameCapacity:CHUNK];
    if (!cleaned) return error;
    // What the unit gives first is from before the start.
    for (size_t late = llround(unit.AUAudioUnit.latency * RATE); late > 0; late -= b.frameLength)
        if ([engine renderOffline:(uint32_t)MIN(late, CHUNK) toBuffer:b error:&error] != AVAudioEngineManualRenderingStatusSuccess) return error;

    enum { EDGE = 8 };
    NSMutableData *memory = [NSMutableData dataWithLength:(ticks * 3 + blocks * 11) * sizeof(float)];
    float *peak = memory.mutableBytes, *level = peak + ticks, *safe = level + ticks, *power = safe + ticks, *gain = power + blocks * 10;
    float recent[2 * EDGE + CHUNK] = {}, weighted[CHUNK], delays[6] = {};
    vDSP_biquad_Setup filter = weighting();
    bool ok = true;
    for (size_t i = 0; i < blocks && ok; i++) @autoreleasepool {
        ok = [engine renderOffline:CHUNK toBuffer:b error:&error] == AVAudioEngineManualRenderingStatusSuccess && [cleaned writeFromBuffer:b error:&error];
        const float *v = b.floatChannelData[0];
        vDSP_biquad(filter, delays, v, 1, weighted, 1, CHUNK);
        for (int k = 0; k < 10; k++) vDSP_measqv(weighted + k * CHUNK / 10, 1, &power[i * 10 + k], CHUNK / 10);
        // Peaks lag by a sixth of a tick, which the look ahead of the limiter covers.
        memcpy(recent, recent + CHUNK, 2 * EDGE * sizeof *recent);
        memcpy(recent + 2 * EDGE, v, CHUNK * sizeof *recent);
        for (int k = 0; k < BLOCK; k++) peak[i * BLOCK + k] = true_peak(recent + EDGE + k * TICK);
        ok = ok && !tap->torn;
        progress = 0.9 * (i + 1) / blocks;
    }
    vDSP_biquad_DestroySetup(filter);
    [engine stop];
    if (!ok) return error ?: unread;

    // The gain, as a line through a point for each tick.
    even(power, blocks, gain);
    for (size_t t = 0; t < ticks; t++) {
        double at = fmin(fmax((t + 0.5) / BLOCK - 0.5, 0), blocks - 1.0);
        size_t i = (size_t)at, j = MIN(i + 1, blocks - 1);
        level[t] = pow(10, (gain[i] + (gain[j] - gain[i]) * (at - i)) / 20);
    }
    // Holding peaks down takes a little loudness, which is given back until it is right.
    float *after = malloc(blocks * 10 * sizeof *after);
    for (int pass = 0; pass < 4; pass++) {
        limit(peak, level, ticks, safe);
        for (size_t i = 0; i < blocks * 10; i++) {
            float g = safe[i * BEAT + BEAT / 2] * level[i * BEAT + BEAT / 2];
            after[i] = power[i] * g * g;
        }
        double loud = integrated(after, blocks * 10);
        if (loud < -60 || pass == 3) break;
        float more = pow(10, (TARGET - loud) / 20);
        vDSP_vsmul(level, 1, &more, level, 1, ticks);
    }
    free(after);
    vDSP_vmul(level, 1, safe, 1, level, 1, ticks);

    // Second pass: apply it.
    cleaned = nil;
    cleaned = [[AVAudioFile alloc] initForReading:[room URLByAppendingPathComponent:@"cleaned.caf"] error:&error];
    AVAudioFile *out = [[AVAudioFile alloc] initForWriting:[NSURL fileURLWithPath:made] settings:@{ AVFormatIDKey: @(kAudioFormatAppleLossless), AVSampleRateKey: @(RATE), AVNumberOfChannelsKey: @1, AVEncoderBitDepthHintKey: @16 }
                                              commonFormat:AVAudioPCMFormatFloat32 interleaved:NO error:&error];
    if (!cleaned || !out) return error;
    for (size_t i = 0; i < blocks; i++) @autoreleasepool {
        if (![cleaned readIntoBuffer:b frameCount:CHUNK error:&error]) return error;
        float *v = b.floatChannelData[0];
        for (size_t k = 0; k < BLOCK; k++) {
            float a = level[i * BLOCK + k], step = (level[MIN(i * BLOCK + k + 1, ticks - 1)] - a) / TICK;
            vDSP_vrampmul(v + k * TICK, 1, &a, &step, v + k * TICK, 1, TICK);
        }
        b.frameLength = (uint32_t)MIN(CHUNK, samples - i * CHUNK);
        if (b.frameLength && ![out writeFromBuffer:b error:&error]) return error;
        progress = 0.9 + 0.1 * (i + 1) / blocks;
    }
    // Closing the file writes its table. What went wrong there shows when it is opened again.
    out = nil;
    out = [[AVAudioFile alloc] initForReading:[NSURL fileURLWithPath:made] error:&error];
    return (size_t)out.length == samples ? nil : error ?: unread;
}

@end

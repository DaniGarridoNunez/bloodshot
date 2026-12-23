// The song under the video. It gives way to whoever speaks, as the music of a radio host does, and is as loud
// as it should be whatever it was mastered at.
#import "compose.h"

enum { RATE = 48000, BEAT = RATE / 100 };

// Decibels under the voice, in its pauses and while it speaks. Twenty is what WCAG 1.4.7 asks for, so that
// nobody has to strain to follow.
static const double BESIDE = 8, UNDER = 20;
// LUFS where nobody speaks in the whole recording: as loud as a voice would be.
static const double ALONE = -16;
// Seconds. It is down when the first word begins, and holds on after the last. A pause has to leave it a moment
// at the top, or it would only pump.
static const double FALL = 0.4, HOLD = 0.3, RISE = 1.1, PAUSE = FALL + HOLD + RISE + 0.4;
// It starts softly and fades out at the end of the video.
static const double SOFT = 0.8, OUT = 2.5;
// Between the end of the song and its next beginning. Too short to put a loop out of step. The mixer is a few
// samples late with a ramp, so the end goes on a little longer than it can be heard.
static const double JOIN = 0.03, SPARE = 0.01;

@interface Song ()
@property (atomic) AVAssetTrack *track;
@end

@implementation Song {
@public
    AVURLAsset *asset;         // Tracks do not keep it alive.
    // Without the silence at both ends, which would tear a hole into a loop. In seconds.
    Spell sounds;
    double loud;               // LUFS.
    float peak;
    NSString *from;            // Where it still has to be copied from, or nil.
    dispatch_group_t work;
    _Atomic uint32_t phase;
    _Atomic float progress;
}

- (instancetype)initWithFile:(NSString *)path { return [self initWithFile:path from:nil]; }

- (instancetype)initWithFile:(NSString *)path from:(NSString *)source {
    self = [super init];
    _path = path;
    from = source;
    phase = WORKING;
    work = dispatch_group_create();
    dispatch_group_async(work, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        if ([self bring] && [self listen]) {
            self->phase = DONE;
            return;
        }
        if (self->from) [NSFileManager.defaultManager removeItemAtPath:path error:NULL];
        self->phase = FAILED;
    });
    return self;
}

- (void)wait:(_Atomic bool *)stop {
    while (dispatch_group_wait(work, dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_MSEC)) && !*stop) {}
}

- (Job)job { return (Job) { .phase = phase, .progress = phase == DONE ? 1 : progress }; }

- (double)seconds { return phase == DONE ? sounds.b - sounds.a : 0; }

- (bool)bring {
    if (!from) return true;
    NSFileManager *files = NSFileManager.defaultManager;
    NSError *error;
    // One that nobody wanted in the end may have this name.
    [files removeItemAtPath:_path error:NULL];
    if ([files copyItemAtPath:from toPath:_path error:&error]) return true;
    lens_fail([NSString stringWithFormat:@"“%@” could not be copied into the recording. %@", from.lastPathComponent, error.localizedDescription].UTF8String);
    return false;
}

- (bool)listen {
    asset = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:_path] options:@{ AVURLAssetPreferPreciseDurationAndTimingKey: @YES }];
    AVAssetTrack *track = heard(asset).firstObject;
    size_t beats = track ? (size_t)(CMTimeGetSeconds(CMTimeRangeGetEnd(track.timeRange)) * RATE / BEAT) : 0;
    NSMutableData *memory = [NSMutableData dataWithLength:beats * sizeof(float)];
    float *power = memory.mutableBytes, v[2 * BEAT], weighted[BEAT], delays[2][6] = {};
    vDSP_biquad_Setup filter = weighting();
    Tap *tap = track ? [[Tap alloc] initWithTrack:track channels:2] : nil;
    for (size_t i = 0; i < beats && !tap->torn; i++) @autoreleasepool {
        [tap pour:v count:BEAT];
        for (int c = 0; c < 2; c++) {
            float mean, top;
            vDSP_biquad(filter, delays[c], v + c, 2, weighted, 1, BEAT);
            vDSP_measqv(weighted, 1, &mean, BEAT);
            vDSP_maxmgv(v + c, 2, &top, BEAT);
            power[i] += mean;
            peak = fmaxf(peak, top);
        }
        progress = (i + 1.0) / beats;
    }
    vDSP_biquad_DestroySetup(filter);
    loud = integrated(power, beats);
    if (!tap || tap->torn || loud < -70) {
        if (from) lens_fail([NSString stringWithFormat:@"“%@” has no sound that can be read.", from.lastPathComponent].UTF8String);
        return false;
    }
    size_t a = 0, b = beats;
    while (lufs(power[a]) < loud - 40) a++;
    while (lufs(power[b - 1]) < loud - 40) b--;
    sounds = (Spell) { a * (double)BEAT / RATE, b * (double)BEAT / RATE };
    self.track = track;
    return true;
}

@end

AVAssetTrack *speaker(Plan *plan, Take *take) {
    for (int t = TRACK_MIC; t >= TRACK_SYSTEM; t--) if (take->sound[t] && plan->volume[t] > 0) return track_for(plan, take, t);
    return nil;
}

Wave *speaking(Plan *plan, Take *take) {
    AVAssetTrack *now = speaker(plan, take);
    Wave *w = now ? [Wave of:now in:take] : nil;
    return !w || w.peaks || now != take->voice.track ? w : [Wave of:take->sound[TRACK_MIC] in:take];
}

AVAssetTrack *song_for(Plan *plan, Take *take) {
    AVAssetTrack *track = plan->song.track;
    Wave *w = track ? speaking(plan, take) : nil;
    return w && !w.peaks ? nil : track;
}

NSData *talk(NSData *words) {
    const Spell *all = words.bytes;
    NSMutableData *out = [NSMutableData data];
    for (size_t i = 0; i < words.length / sizeof *all; i++) {
        Spell *last = out.length ? (Spell *)((char *)out.mutableBytes + out.length) - 1 : NULL;
        if (last && all[i].a - last->b < PAUSE) last->b = fmax(last->b, all[i].b);
        else [out appendBytes:&all[i] length:sizeof all[i]];
    }
    return out;
}

double way(NSData *talk, double t) {
    const Spell *words = talk.bytes;
    double low = 0;
    for (size_t i = 0; i < talk.length / sizeof *words; i++) low = fmax(low, fmin(fmin((t - words[i].a + FALL) / FALL, (words[i].b + HOLD + RISE - t) / RISE), 1));
    return low;
}

void way_bends(NSData *talk, void (^bend)(double)) {
    const Spell *words = talk.bytes;
    for (size_t i = 0; i < talk.length / sizeof *words; i++) bend(words[i].a - FALL), bend(words[i].a), bend(words[i].b + HOLD), bend(words[i].b + HOLD + RISE);
}

static int by_size(const void *a, const void *b) { return (*(double *)a > *(double *)b) - (*(double *)a < *(double *)b); }

// When somebody speaks in the finished video, in the take or over it.
static NSData *said(Plan *plan, Wave *wave) {
    const Cut *cuts = plan->cuts.bytes;
    const Spell *words = wave.spoken.bytes;
    NSMutableData *out = [NSMutableData data];
    double at = 0;
    for (size_t i = 0; i < plan->cuts.length / sizeof *cuts; i++) {
        Cut c = cuts[i];
        for (size_t k = 0; k < wave.spoken.length / sizeof *words; k++) {
            double a = fmax(words[k].a, c.a), b = fmin(words[k].b, c.b);
            if (a >= b) continue;
            [out appendBytes:&(Spell) { at + (a - c.a) / c.speed, at + (b - c.a) / c.speed } length:sizeof(Spell)];
        }
        at += (c.b - c.a) / c.speed;
    }
    [out appendData:over_words(plan)];
    qsort(out.mutableBytes, out.length / sizeof(Spell), sizeof(Spell), by_size);
    return talk(out);
}

bool lay_song(Plan *plan, Take *take, AVMutableComposition *out, NSMutableArray *inputs, NSError **error) {
    Song *song = plan->song;
    Wave *wave = speaking(plan, take);
    NSData *list = said(plan, wave);
    const Spell *words = list.bytes;
    size_t n = list.length / sizeof *words;
    double end = plan.duration, soft = fmin(SOFT, end / 4), away = fmin(OUT, end / 2);
    double rest = wave.spoken.length ? wave.voice - BESIDE : n ? ALONE - BESIDE : ALONE;
    double gain = fmin(pow(10, (rest - song->loud) / 20), 1 / song->peak) * plan->level, given = 1 - pow(10, (BESIDE - UNDER) / 20);

    // Two tracks take turns, so that each time the song begins again it does so over its own end.
    double length = song->sounds.b - song->sounds.a, join = fmin(JOIN, length / 4), step = length - join - fmin(SPARE, length / 4);
    for (int turn = 0; turn < (length < end ? 2 : 1); turn++) {
        AVMutableCompositionTrack *track = [out addMutableTrackWithMediaType:AVMediaTypeAudio preferredTrackID:kCMPersistentTrackID_Invalid];
        AVMutableAudioMixInputParameters *input = [AVMutableAudioMixInputParameters audioMixInputParametersWithTrack:track];
        // Where its loudness bends.
        NSMutableData *bends = [NSMutableData data];
        void (^bend)(double) = ^(double t) { if (t > 0 && t < end) [bends appendBytes:&t length:sizeof t]; };
        bend(soft), bend(end - away);
        way_bends(list, bend);
        for (int k = turn; k * step < end; k += 2) {
            double start = k * step, stop = fmin(start + length, end);
            CMTimeRange part = CMTimeRangeFromTimeToTime(CMTimeMakeWithSeconds(song->sounds.a, RATE), CMTimeMakeWithSeconds(song->sounds.a + stop - start, RATE));
            if (![track insertTimeRange:part ofTrack:song.track atTime:CMTimeMakeWithSeconds(start, RATE) error:error]) return false;
            bend(start), bend(start + join), bend(start + step), bend(start + step + join);
        }
        qsort(bends.mutableBytes, bends.length / sizeof(double), sizeof(double), by_size);
        [bends appendBytes:&end length:sizeof end];

        // Adding a ramp takes as long as there are ramps, so none are made where it stays as it is.
        [input setVolume:0 atTime:kCMTimeZero];
        CMTime was = kCMTimeZero;
        float level = 0;
        size_t now = 0;
        const double *all = bends.bytes;
        for (size_t i = 0; i < bends.length / sizeof *all; i++) {
            double t = all[i];
            CMTime at = CMTimeMakeWithSeconds(t, RATE);
            if (CMTimeCompare(at, was) <= 0) continue;
            while (now + 1 < n && words[now + 1].a - FALL <= t) now++;
            double low = n ? fmin(fmin((t - words[now].a + FALL) / FALL, (words[now].b + HOLD + RISE - t) / RISE), 1) : 0;
            int k = (int)(t / step);
            double into = fmin((t - k * step) / join, 1), mine = k % 2 == turn ? into : k ? 1 - into : 0;
            float next = gain * (1 - given * fmax(low, 0)) * fmin(fmin(t / soft, (end - t) / away), 1) * mine;
            if (next != level) [input setVolumeRampFromStartVolume:level toEndVolume:next timeRange:CMTimeRangeFromTimeToTime(was, at)];
            was = at, level = next;
        }
        [inputs addObject:input];
    }
    return true;
}

static Song *brought;

void lens_bring(Bytes from, size_t n, Bytes to, size_t m) { brought = [[Song alloc] initWithFile:text(to, m) from:text(from, n)]; }

void lens_brought(Job *out) { *out = brought.job; }

Song *song_at(NSString *path) { return [brought.path isEqual:path] ? brought : [[Song alloc] initWithFile:path]; }

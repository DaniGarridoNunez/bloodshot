// Voice-overs under and over the rest of the sound. Each is as loud as a voice should be, the microphone is
// silent under it, and the Mac's sound goes down for its words as the song does.
#import "compose.h"

enum { RATE = 48000 };

// LUFS of a voice in an export, and the most decibels that a soft one is raised by: more would be mostly room.
static const double LOUD = -16, MOST = 30;
// What its peaks stay under, with room for the bits that an encoder adds and for what is left of the other sounds.
static const double CEILING = 0.85;
// Decibels that the Mac's sound goes down by. As for the song, twenty is what WCAG 1.4.7 asks for.
static const double UNDER = 20;
// Seconds. Sound that jumps clicks, so it dips on each side of a cut, and a voice comes and goes over a moment.
static const double DIP = 0.006, EDGE = 0.01;

@interface Spoke ()
@property (atomic) AVAssetTrack *track;
@property (atomic) bool lost;
@end

@implementation Spoke {
    AVURLAsset *asset;         // Tracks do not keep it alive.
    dispatch_group_t work;
}

// Those of the open take. Main thread only.
static NSMutableDictionary<NSNumber *, Spoke *> *known;

+ (instancetype)number:(uint32_t)n {
    Spoke *s = known[@(n)];
    if (s) return s;
    s = [Spoke new];
    s->work = dispatch_group_create();
    NSString *path = [over_folder() stringByAppendingPathComponent:[NSString stringWithFormat:@"over-%u.m4a", n]];
    dispatch_group_async(s->work, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        s->asset = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:path] options:@{ AVURLAssetPreferPreciseDurationAndTimingKey: @YES }];
        AVAssetTrack *track = heard(s->asset).firstObject;
        s->_wave = track ? [Wave of:track in:nil] : nil;
        _Atomic bool never = false;
        [s->_wave wait:&never];
        s.track = track;
        s.lost = !track;
    });
    if (!known) known = [NSMutableDictionary dictionary];
    return known[@(n)] = s;
}

- (void)wait:(_Atomic bool *)stop {
    while (dispatch_group_wait(work, dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_MSEC)) && !*stop) {}
}

@end

// What makes a voice as loud as it should be without clipping its words. Of its hundredths of a second one in 500
// may be louder, or a knock on the desk would make all of it soft.
static float evened(Wave *w) {
    // Where nobody says a word there is nothing to go by.
    if (!isfinite(w.voice)) return 1;
    NSMutableData *ranked = w.peaks.mutableCopy;
    size_t n = ranked.length / sizeof(float);
    vDSP_vsort(ranked.mutableBytes, n, 1);
    double peak = ((float *)ranked.mutableBytes)[n - 1 - n / 500];
    return fmin(pow(10, fmin(LOUD - w.voice, MOST) / 20), CEILING / peak);
}

NSString *over_folder(void) { return opening.folder; }
void forget_over(uint32_t n) { [known removeObjectForKey:@(n)]; }
double sound_seconds(NSURL *file) {
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:file options:@{ AVURLAssetPreferPreciseDurationAndTimingKey: @YES }];
    AVAssetTrack *track = heard(asset).firstObject;
    return track ? CMTimeGetSeconds(CMTimeRangeGetEnd(track.timeRange)) : 0;
}
void forget_overs(void) {
    known = nil;
    forget_speech();
}

// Those that can be laid, with where they are heard.
static void each_over(Plan *plan, void (^use)(Spoke *spoke, Over o)) {
    const Over *list = plan->overs.bytes;
    for (size_t i = 0; i < plan->overs.length / sizeof *list; i++) {
        Spoke *s = plan->spokes[i];
        if (!s.track) continue;
        Over o = list[i];
        // After a crash the file can be a second shorter than was said.
        o.length = fmin(o.length, CMTimeGetSeconds(CMTimeRangeGetEnd(s.track.timeRange)) - o.from);
        if (o.length > 2 * EDGE) use(s, o);
    }
}

NSArray *laid_overs(Plan *plan) {
    NSMutableArray *out = [NSMutableArray array];
    each_over(plan, ^(Spoke *s, Over o) { [out addObject:@[ s.track, @(o.at), @(o.from), @(o.length) ]]; });
    return out;
}

NSData *over_words(Plan *plan) {
    NSMutableData *out = [NSMutableData data];
    each_over(plan, ^(Spoke *s, Over o) {
        const Spell *words = s.wave.spoken.bytes;
        for (size_t i = 0; i < s.wave.spoken.length / sizeof *words; i++) {
            Spell w = { o.at + fmax(words[i].a - o.from, 0), o.at + fmin(words[i].b - o.from, o.length) };
            if (w.a < w.b) [out appendBytes:&w length:sizeof w];
        }
    });
    return out;
}

static int by_size(const void *a, const void *b) { return (*(double *)a > *(double *)b) - (*(double *)a < *(double *)b); }

void make_room(Plan *plan, int which, float volume, NSData *dips, AVMutableAudioMixInputParameters *input) {
    const double *dip = dips.bytes;
    size_t cuts = dips.length / sizeof *dip;
    NSData *words = which == TRACK_SYSTEM ? talk(over_words(plan)) : nil;
    NSMutableData *blocks = [NSMutableData data], *bends = [NSMutableData data];
    // As long as the edit says, also where the file is shorter or gone: nobody wanted to hear this.
    const Over *overs = plan->overs.bytes;
    for (size_t i = 0; which == TRACK_MIC && i < plan->overs.length / sizeof *overs; i++) [blocks appendBytes:&(Spell) { overs[i].at, overs[i].at + overs[i].length } length:sizeof(Spell)];
    const Spell *block = blocks.bytes;
    size_t n = blocks.length / sizeof *block;
    double end = plan.duration;
    void (^bend)(double) = ^(double t) { if (t > 0 && t < end) [bends appendBytes:&t length:sizeof t]; };
    for (size_t i = 0; i < cuts; i++) bend(dip[i] - DIP), bend(dip[i]), bend(dip[i] + DIP);
    for (size_t i = 0; i < n; i++) bend(block[i].a - EDGE), bend(block[i].a), bend(block[i].b), bend(block[i].b + EDGE);
    way_bends(words, bend);
    qsort(bends.mutableBytes, bends.length / sizeof(double), sizeof(double), by_size);
    [bends appendBytes:&end length:sizeof end];

    const double given = 1 - pow(10, -UNDER / 20);
    float (^at)(double) = ^float(double t) {
        double v = 1;
        for (size_t i = 0; i < cuts; i++) v = fmin(v, fabs(t - dip[i]) / DIP);
        for (size_t i = 0; i < n; i++) v = fmin(v, fmax(fmax(block[i].a - t, t - block[i].b), 0) / EDGE);
        return volume * v * (1 - given * way(words, t));
    };
    float level = at(0);
    [input setVolume:level atTime:kCMTimeZero];
    CMTime was = kCMTimeZero;
    const double *all = bends.bytes;
    for (size_t i = 0; i < bends.length / sizeof *all; i++) {
        CMTime to = CMTimeMakeWithSeconds(all[i], RATE);
        if (CMTimeCompare(to, was) <= 0) continue;
        float next = at(all[i]);
        if (next != level) [input setVolumeRampFromStartVolume:level toEndVolume:next timeRange:CMTimeRangeFromTimeToTime(was, to)];
        was = to, level = next;
    }
}

bool lay_overs(Plan *plan, AVMutableComposition *out, NSMutableArray *inputs, NSError **error) {
    if (!laid_overs(plan).count) return true;
    // They never overlap, so one track holds them all.
    AVMutableCompositionTrack *track = [out addMutableTrackWithMediaType:AVMediaTypeAudio preferredTrackID:kCMPersistentTrackID_Invalid];
    AVMutableAudioMixInputParameters *input = [AVMutableAudioMixInputParameters audioMixInputParametersWithTrack:track];
    [input setVolume:0 atTime:kCMTimeZero];
    __block bool ok = true;
    __block NSError *why;
    each_over(plan, ^(Spoke *s, Over o) {
        CMTime (^at)(double) = ^(double t) { return CMTimeMakeWithSeconds(t, RATE); };
        ok = ok && [track insertTimeRange:CMTimeRangeFromTimeToTime(at(o.from), at(o.from + o.length)) ofTrack:s.track atTime:at(o.at) error:&why];
        float level = o.level * evened(s.wave);
        [input setVolumeRampFromStartVolume:0 toEndVolume:level timeRange:CMTimeRangeFromTimeToTime(at(o.at), at(o.at + EDGE))];
        [input setVolumeRampFromStartVolume:level toEndVolume:0 timeRange:CMTimeRangeFromTimeToTime(at(o.at + o.length - EDGE), at(o.at + o.length))];
    });
    [inputs addObject:input];
    if (!ok && error) *error = why;
    return ok;
}

size_t lens_over_wave(uint32_t n, float *out, size_t cap) {
    size_t live = speech_wave(n, out, cap);
    if (live) return live;
    Spoke *s = [Spoke number:n];
    if (!s.track) return 0;
    const float *peak = s.wave.peaks.bytes;
    size_t k = MIN(cap, s.wave.peaks.length / sizeof *peak / 2);
    for (size_t i = 0; i < k; i++) out[i] = sqrtf(fmaxf(peak[2 * i], peak[2 * i + 1]));
    return k;
}

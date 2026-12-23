// The sound of a mouse button. It is made here, because nobody's recording of one may go into everybody's videos.
#import "compose.h"

// No two clicks of a hand sound the same, and the same sample over and over is what gives a fake away.
enum { RATE = 48000, KINDS = 5, LONG = RATE * 7 / 100 };

// Bits of hard plastic ring for a few milliseconds. The lowest is the shell of the mouse and rings the longest.
static float ring(double t, double pitch) {
    static const struct { double hz, level, fade; } parts[] = { { 410, 0.35, 0.010 }, { 1750, 0.8, 0.0045 }, { 2900, 1, 0.003 }, { 4600, 0.6, 0.0018 }, { 7300, 0.3, 0.001 } };
    double sum = 0;
    for (size_t i = 0; i < sizeof parts / sizeof *parts; i++) sum += parts[i].level * sin(2 * M_PI * parts[i].hz * pitch * t) * exp(-t / parts[i].fade);
    return t < 0 ? 0 : sum;
}

static AVAssetTrack *clicks(void) {
    static AVURLAsset *asset;
    static AVAssetTrack *track;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // The peak is at -16 dB full scale, well under a voice. The spring under the button gives a second, smaller one.
        const double level = 0.158, spring = 0.011;
        AVAudioFormat *mono = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:RATE channels:1];
        AVAudioPCMBuffer *all = [[AVAudioPCMBuffer alloc] initWithPCMFormat:mono frameCapacity:KINDS * LONG];
        float *v = all.floatChannelData[0];
        all.frameLength = all.frameCapacity;
        for (int k = 0; k < KINDS; k++) {
            double pitch = 1 + 0.035 * (k * 3 % KINDS - KINDS / 2);
            for (int i = 0; i < LONG; i++) v[k * LONG + i] = ring(i / (double)RATE, pitch) + 0.3 * ring(i / (double)RATE - spring, pitch * 1.12);
        }
        float top;
        vDSP_maxmgv(v, 1, &top, all.frameLength);
        float by = level / top;
        vDSP_vsmul(v, 1, &by, v, 1, all.frameLength);
        NSURL *file = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"bloodshot-click.wav"]];
        [[[AVAudioFile alloc] initForWriting:file settings:mono.settings error:NULL] writeFromBuffer:all error:NULL];
        asset = [AVURLAsset assetWithURL:file];
        track = heard(asset).firstObject;
    });
    return track;
}

bool lay_clicks(Plan *plan, AVMutableComposition *out, NSMutableArray *inputs, NSError **error) {
    const double *when = plan->clicks.bytes;
    size_t n = plan->clicks.length / sizeof *when;
    const Cut *cuts = plan->cuts.bytes;
    NSMutableData *times = [NSMutableData data];
    double at = 0;
    for (size_t i = 0; i < plan->cuts.length / sizeof *cuts; i++) {
        for (size_t k = 0; k < n; k++) {
            if (when[k] < cuts[i].a || when[k] >= cuts[i].b) continue;
            double t = at + (when[k] - cuts[i].a) / cuts[i].speed;
            [times appendBytes:&t length:sizeof t];
        }
        at += (cuts[i].b - cuts[i].a) / cuts[i].speed;
    }
    n = times.length / sizeof(double);
    AVAssetTrack *sound = n ? clicks() : nil;
    if (!sound) return true;
    AVMutableCompositionTrack *track = [out addMutableTrackWithMediaType:AVMediaTypeAudio preferredTrackID:kCMPersistentTrackID_Invalid];
    const double *t = times.bytes;
    for (size_t i = 0; i < n; i++) {
        // One that comes before the last has died away ends it.
        CMTime start = CMTimeMakeWithSeconds(t[i], RATE), next = CMTimeMakeWithSeconds(i + 1 < n ? t[i + 1] : at, RATE);
        CMTime length = CMTimeMinimum(CMTimeMake(LONG, RATE), CMTimeSubtract(next, start));
        if (length.value > 0 && ![track insertTimeRange:CMTimeRangeMake(CMTimeMake(i % KINDS * LONG, RATE), length) ofTrack:sound atTime:start error:error]) return false;
    }
    [inputs addObject:[AVMutableAudioMixInputParameters audioMixInputParametersWithTrack:track]];
    return true;
}

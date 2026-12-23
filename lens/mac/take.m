// A take as loaded from its folder, and the edit laid over it.
#import "compose.h"

@implementation Image
@end

@implementation Take

- (instancetype)initWithFolder:(NSString *)folder camStart:(double)start system:(bool)system mic:(bool)mic {
    self = [super init];
    cam_start = start;
    asset = [AVURLAsset assetWithURL:[NSURL fileURLWithPath:[folder stringByAppendingPathComponent:@"screen.mov"]]];
    screen = [[Film alloc] initWithAsset:asset];
    if (!screen) return nil;
    NSString *cam = [folder stringByAppendingPathComponent:@"camera.mov"];
    if ([NSFileManager.defaultManager fileExistsAtPath:cam])
        camera = [[Film alloc] initWithAsset:[AVURLAsset assetWithURL:[NSURL fileURLWithPath:cam]]];
    if (camera) matte = [[Matte alloc] initWithCamera:camera folder:folder];
    if (camera) faces = [[Faces alloc] initWithCamera:camera start:start folder:folder];

    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    __block NSArray<AVAssetTrack *> *tracks = nil;
    [asset loadTracksWithMediaType:AVMediaTypeAudio completionHandler:^(NSArray<AVAssetTrack *> *found, NSError *e) {
        tracks = found;
        dispatch_semaphore_signal(done);
    }];
    dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
    NSUInteger next = 0;
    if (system && next < tracks.count) sound[TRACK_SYSTEM] = tracks[next++];
    if (mic && next < tracks.count) sound[TRACK_MIC] = tracks[next++];
    if (sound[TRACK_MIC]) voice = [Voice of:sound[TRACK_MIC] in:folder];

    NSMutableData *shapes = [NSMutableData data];
    cursors = load_cursors(folder, shapes);
    cursor_shapes = shapes;
    return self;
}

@end

@implementation Plan

- (instancetype)init {
    self = [super init];
    // On a plate at the bottom, until somebody says otherwise.
    lettering = (CaptionStyle) { .rgb = 0xFFFFFF, .em = 0.043f, .wide = 24, .side = 0.06f, .top = 0.055f, .bottom = 0.945f, .at = 1 };
    return self;
}

- (id)copyWithZone:(NSZone *)zone {
    Plan *p = [Plan new];
    p->frames = frames;
    p->fps = fps;
    p->cuts = cuts;
    p->volume[0] = volume[0];
    p->volume[1] = volume[1];
    p->clean = clean;
    p->song = song;
    p->level = level;
    p->clicks = clicks;
    p->overs = overs;
    p->spokes = spokes;
    p->style = style;
    p->image = image;
    p->veils = veils;
    p->labels = labels;
    p->beats = beats;
    p->callouts = callouts;
    p->said = said;
    p->words = words;
    p->lettering = lettering;
    return p;
}

- (uint32_t)count { return (uint32_t)(frames.length / sizeof(Frame)); }

- (double)duration {
    const Cut *c = cuts.bytes;
    double sum = 0;
    for (size_t i = 0; i < cuts.length / sizeof *c; i++) sum += (c[i].b - c[i].a) / c[i].speed;
    return sum;
}

- (int64_t)pictures:(uint32_t)rate { return MAX((int64_t)ceil(self.duration * rate - 1e-6), 1); }

- (bool)cuts_out {
    const Frame *f = frames.bytes;
    if (style.cam_back) for (uint32_t i = 0; i < self.count; i++) if (f[i].cam_alpha > 0) return true;
    return false;
}

- (uint32_t)at:(double)t {
    // A hair of slack, so frame i is found at i / fps.
    double i = floor(t * fps + 1e-3);
    return (uint32_t)fmin(fmax(i, 0), self.count - 1.0);
}

- (double)speedAt:(double)t {
    const Cut *c = cuts.bytes;
    double end = 0;
    for (size_t i = 0; i < cuts.length / sizeof *c; i++) {
        end += (c[i].b - c[i].a) / c[i].speed;
        if (t < end) return c[i].speed;
    }
    return 1;
}

- (bool)runsOn:(double)a to:(double)b {
    const Cut *c = cuts.bytes;
    double end = 0;
    for (size_t i = 0; i + 1 < cuts.length / sizeof *c; i++) {
        end += (c[i].b - c[i].a) / c[i].speed;
        if (a < end - 1e-6 && b >= end - 1e-6 && fabs(c[i + 1].a - c[i].b) > 1e-3) return false;
    }
    return true;
}

@end

AVAssetTrack *track_for(Plan *plan, Take *take, int track) {
    return (track == TRACK_MIC && plan->clean ? take->voice.track : nil) ?: take->sound[track];
}

AVMutableComposition *cut_sound(Plan *plan, Take *take, AVMutableAudioMix **mix, NSError **error) {
    // Fine enough that no sample at 48 kHz lands beside its place.
    const int32_t scale = 48000;
    const double fade = 0.006;
    AVMutableComposition *out = [AVMutableComposition composition];
    NSMutableArray *inputs = [NSMutableArray array];
    const Cut *cuts = plan->cuts.bytes;
    size_t n = plan->cuts.length / sizeof *cuts;
    bool over = laid_overs(plan).count;
    for (int t = 0; t < 2; t++) {
        AVAssetTrack *from = track_for(plan, take, t);
        if (!from) continue;
        double end = CMTimeGetSeconds(CMTimeRangeGetEnd(from.timeRange));
        AVMutableCompositionTrack *track = [out addMutableTrackWithMediaType:AVMediaTypeAudio preferredTrackID:kCMPersistentTrackID_Invalid];
        AVMutableAudioMixInputParameters *input = [AVMutableAudioMixInputParameters audioMixInputParametersWithTrack:track];
        input.audioTimePitchAlgorithm = AVAudioTimePitchAlgorithmSpectral;
        float volume = plan->volume[t];
        if (!over) [input setVolume:volume atTime:kCMTimeZero];
        NSMutableData *dips = [NSMutableData data];
        double at = 0;
        for (size_t i = 0; i < n; i++) {
            double stop = fmin(cuts[i].b, end);
            double next = at + (cuts[i].b - cuts[i].a) / cuts[i].speed;
            if (stop > cuts[i].a) {
                CMTime start = CMTimeMakeWithSeconds(at, scale);
                CMTimeRange span = CMTimeRangeFromTimeToTime(CMTimeMakeWithSeconds(cuts[i].a, scale), CMTimeMakeWithSeconds(stop, scale));
                if (![track insertTimeRange:span ofTrack:from atTime:start error:error]) return nil;
                if (cuts[i].speed != 1)
                    [track scaleTimeRange:CMTimeRangeMake(start, span.duration) toDuration:CMTimeSubtract(CMTimeMakeWithSeconds(at + (stop - cuts[i].a) / cuts[i].speed, scale), start)];
                // Sound that jumps clicks, so it dips on each side of a cut.
                if (i > 0 && fabs(cuts[i].a - cuts[i - 1].b) > 1e-3 && over) [dips appendBytes:&at length:sizeof at];
                else if (i > 0 && fabs(cuts[i].a - cuts[i - 1].b) > 1e-3) {
                    CMTime dip = CMTimeMakeWithSeconds(fade, scale);
                    [input setVolumeRampFromStartVolume:volume toEndVolume:0 timeRange:CMTimeRangeMake(CMTimeSubtract(start, dip), dip)];
                    [input setVolumeRampFromStartVolume:0 toEndVolume:volume timeRange:CMTimeRangeMake(start, dip)];
                }
            }
            at = next;
        }
        if (over) make_room(plan, t, volume, dips, input);
        [inputs addObject:input];
    }
    if (over && !lay_overs(plan, out, inputs, error)) return nil;
    if (song_for(plan, take) && !lay_song(plan, take, out, inputs, error)) return nil;
    if (plan->clicks.length && !lay_clicks(plan, out, inputs, error)) return nil;
    if (inputs.count == 0) return nil;
    *mix = [AVMutableAudioMix audioMix];
    (*mix).inputParameters = inputs;
    return out;
}

uint32_t coming(Plan *plan, Film *film, double shift, double t, double dt, uint32_t far, uint32_t *list, uint32_t n) {
    const Frame *frames = plan->frames.bytes;
    uint32_t found = 0;
    for (uint32_t k = 0; k <= far && found < n; k++) {
        uint32_t at = [film at:frames[[plan at:t + k * dt]].src - shift];
        bool known = false;
        for (uint32_t i = 0; i < found; i++) known |= list[i] == at;
        if (!known) list[found++] = at;
    }
    return found;
}

@implementation Feed {
    double every;
    Lane *lanes[2];
    Still *last[2];
    Masks *masks;
}

- (instancetype)initWithPlan:(Plan *)p take:(Take *)t every:(double)dt {
    self = [super init];
    plan = p;
    take = t;
    every = dt;
    lanes[0] = [[Lane alloc] initWithFilm:take->screen];
    if (take->camera) lanes[1] = [[Lane alloc] initWithFilm:take->camera];
    if (take->camera && [plan cuts_out]) masks = [[Masks alloc] initWithMatte:take->matte];
    return self;
}

- (bool)at:(double)t screen:(Still **)screen camera:(Still **)camera {
    Film *films[] = { take->screen, take->camera };
    double shift[] = { 0, take->cam_start };
    enum { AHEAD = 12 };
    uint32_t list[2][AHEAD], n[2];
    for (int i = 0; i < 2; i++) if (lanes[i]) [lanes[i] want:list[i] count:n[i] = coming(plan, films[i], shift[i], t, every, 4 * AHEAD, list[i], AHEAD)];
    // A picture that will not decode is covered by the one before it.
    for (int i = 0; i < 2; i++) if (lanes[i]) last[i] = [lanes[i] wait:list[i][0]] ?: last[i];
    if (masks && last[1]) {
        if (take->matte.film) [masks want:list[1] count:n[1] from:lanes[1]];
        [masks wait:last[1]];
    }
    *screen = last[0];
    *camera = last[1];
    return last[0] != nil;
}

- (void)stop {
    [lanes[0] stop];
    [lanes[1] stop];
    [masks stop];
}

@end

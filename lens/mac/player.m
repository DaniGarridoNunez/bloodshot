// The open take: its clock, its sound, and the live preview. Main thread only, and nothing here waits
// for a decoder or the GPU except `lens_still`, which has to.
#import "compose.h"
#import <ImageIO/ImageIO.h>
#import <QuartzCore/QuartzCore.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

@implementation Opening
@end

// How far the sound of a start has come.
@interface Start : NSObject
@property (atomic) bool in_place;
@property (atomic) bool filled;
@end
@implementation Start
@end

// A picture the GPU is drawing.
typedef struct {
    CVPixelBufferRef buffer;
    id<MTLCommandBuffer> work;
} Drawing;

// Everything a drawn picture depends on.
typedef struct {
    uint64_t edition;
    uint32_t frame, screen, camera, image, w, h;
    simd_float2 slip;
} Drawn;

Plan *open_plan;
Opening *opening;
static uint64_t edition;   // Counts changes to the plan.
static Take *take;
static Renderer *renderer;
static Lane *lanes[2];
static Masks *masks;       // Of the camera.

// Output second while still. While playing it is the host clock less `began`.
static double rest;
static double began;
static double until;       // Where it stops while somebody speaks over it, which nobody hears it for. Otherwise 0.
static enum { STILL, STARTING, PLAYING } motion;
static AVPlayer *player;
static Start *start;
static double asked;       // When playing was asked for.
static bool sound_stale, mix_stale;
// What the player was given: the track of the microphone, the song, and whom it gives way to.
static AVAssetTrack *playing_mic, *playing_song;
static Wave *heeded;
static NSArray *playing_overs;
static double cut_at;      // When the cuts last changed, on the host clock.

// When new frames show another part of the camera picture than the old ones did, as they do once more is known
// about where the face is, the preview glides there. This is how far off it was at `since`, and how fast it
// was closing in.
static struct {
    simd_float2 off, speed;
    double since;
} slip;

enum { MOST_DRAWING = 3 };
// Pictures of one kind, on their way to the window.
typedef struct {
    CVPixelBufferPoolRef pool;
    uint32_t w, h;
    Drawing drawing[MOST_DRAWING];
    int drawings;
    CVPixelBufferRef handed[2];
} Stream;
static Stream composed, whole;
static Drawn drawn;
static Still *shown[2];
static Renderer *whole_renderer;  // Of its own, because each keeps the backdrop it drew last.
static NSData *whole_veils;       // What `whole` was last drawn with. Nil to draw it anew.
static uint32_t whole_at;

dispatch_queue_t loading(void) {
    static dispatch_queue_t q;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ q = dispatch_queue_create("vial.load", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0)); });
    return q;
}

NSString *text(Bytes bytes, size_t n) {
    return [[NSString alloc] initWithBytes:bytes length:n encoding:NSUTF8StringEncoding];
}

Take *open_take(void) {
    if (!take && opening.take) {
        take = opening.take;
        renderer = [Renderer new];
        lanes[0] = [[Lane alloc] initWithFilm:take->screen];
        lanes[1] = take->camera ? [[Lane alloc] initWithFilm:take->camera] : nil;
        masks = take->matte ? [[Masks alloc] initWithMatte:take->matte] : nil;
        sound_stale = true;
        if (open_plan->clean) [take->voice make];
    }
    return take;
}

void lens_open(Bytes dir, size_t n, float scale, double cam_start, bool system, bool mic) {
    lens_close();
    open_plan = [Plan new];
    Opening *o = opening = [Opening new];
    NSString *folder = o.folder = text(dir, n);
    dispatch_async(loading(), ^{
        warm_up();
        o.take = [[Take alloc] initWithFolder:folder camStart:cam_start system:system mic:mic];
        if (!o.take) lens_fail([NSString stringWithFormat:@"“%@” has no video that can be read.", folder.lastPathComponent].UTF8String);
        [Callouts warmUp];
        o.over = true;
    });
}

void lens_close(void) {
    stop_strip();
    forget_overs();
    [lanes[0] stop];
    [lanes[1] stop];
    [masks stop];
    lanes[0] = lanes[1] = nil;
    masks = nil;
    shown[0] = shown[1] = nil;
    whole_renderer = nil;
    whole_veils = nil;
    stop_edges();
    opening = nil;
    take = nil;
    open_plan = nil;
    [player pause];
    player = nil;
    playing_mic = playing_song = nil;
    heeded = nil;
    motion = STILL;
    rest = until = 0;
    edition++;
}

// Any change makes a new plan, so an export or a strip in progress keeps its own.
static Plan *changed(void) {
    edition++;
    return open_plan = [open_plan copy];
}

void lens_style(const Style *s) { changed()->style = *s; }

void lens_veils(const Veil *list, size_t n) { changed()->veils = [NSData dataWithBytes:list length:n * sizeof *list]; }

void lens_labels(const Text *list, size_t n, const Beat *beats, size_t m, Bytes words, size_t bytes) {
    Plan *p = changed();
    p->labels = [NSData dataWithBytes:list length:n * sizeof *list];
    p->beats = [NSData dataWithBytes:beats length:m * sizeof *beats];
    p->words = [NSData dataWithBytes:words length:bytes];
}

void lens_lettering(const CaptionStyle *s) { changed()->lettering = *s; }

bool lens_caption(double at, float aspect, float *box, size_t n) {
    if (open_plan.count == 0) return false;
    // Shares of the canvas are the same at any size, but for the rounding.
    simd_float2 size = 1080 * simd_make_float2(fmaxf(aspect, 1), fmaxf(1 / aspect, 1));
    simd_float4 where;
    if (!caption_in(open_plan, [open_plan at:at], size, &where)) return false;
    for (size_t i = 0; i < n; i++) box[i] = where[i] / size[i % 2];
    return true;
}

void lens_callouts(const Callout *list, size_t n, Bytes words, size_t bytes) {
    Plan *p = changed();
    p->callouts = [NSData dataWithBytes:list length:n * sizeof *list];
    p->said = [NSData dataWithBytes:words length:bytes];
}

void lens_backdrop(Bytes path, size_t n) {
    Image *image = n ? [Image new] : nil;
    changed()->image = image;
    if (!image) return;
    NSString *file = text(path, n);
    dispatch_async(loading(), ^{
        image.texture = load_image(file);
        if (!image.texture) lens_fail([NSString stringWithFormat:@"“%@” is not a picture that can be read.", file.lastPathComponent].UTF8String);
    });
}

// The clock.

static void prepare_sound(void) {
    if (!sound_stale) return;
    sound_stale = mix_stale = false;
    playing_mic = track_for(open_plan, take, TRACK_MIC);
    playing_song = song_for(open_plan, take);
    heeded = playing_song ? speaking(open_plan, take) : nil;
    playing_overs = laid_overs(open_plan);
    AVMutableAudioMix *mix;
    AVMutableComposition *sound = cut_sound(open_plan, take, &mix, NULL);
    if (!sound) { player = nil; return; }
    AVPlayerItem *item = [AVPlayerItem playerItemWithAsset:sound];
    item.audioMix = mix;
    item.audioTimePitchAlgorithm = AVAudioTimePitchAlgorithmSpectral;
    if (player) [player replaceCurrentItemWithPlayerItem:item];
    else {
        player = [AVPlayer playerWithPlayerItem:item];
        // One clock for sound and picture. The player keeps up with it.
        player.sourceClock = CMClockGetHostTimeClock();
        player.automaticallyWaitsToMinimizeStalling = NO;
        // A script may press play while somebody sleeps beside the Mac.
        player.muted = getenv("VIAL_DRIVE") != NULL;
    }
}

static void begin(void) {
    prepare_sound();
    motion = STARTING;
    until = 0;
    asked = CACurrentMediaTime();
    [player pause];
    Start *s = start = [Start new];
    CMTime zero = kCMTimeZero;
    [player seekToTime:CMTimeMakeWithSeconds(rest, 48000) toleranceBefore:zero toleranceAfter:zero completionHandler:^(BOOL finished) { s.in_place = finished; }];
}

static void halt(double at) {
    [player pause];
    motion = STILL;
    rest = at;
    until = 0;
}

// The output second now. Moves a start along and stops at the end.
static double now(void) {
    double clock = CACurrentMediaTime();
    if (motion == STARTING) {
        bool silent = !player || rest >= CMTimeGetSeconds(player.currentItem.duration) - 0.02 || player.currentItem.status == AVPlayerItemStatusFailed;
        // Sound that takes this long is not worth waiting for.
        bool late = clock - asked > 1;
        if (!silent && !late) {
            if (!start.in_place || player.status != AVPlayerStatusReadyToPlay) return rest;
            if (!start.filled) {
                static Start *filling;
                if (filling != start) {
                    Start *s = filling = start;
                    [player prerollAtRate:1 completionHandler:^(BOOL finished) { s.filled = true; }];
                }
                return rest;
            }
        }
        const double lead = 0.02;
        began = clock + lead - rest;
        if (!silent) [player setRate:1 time:CMTimeMakeWithSeconds(rest, 48000) atHostTime:CMTimeMakeWithSeconds(clock + lead, 1000000000)];
        motion = PLAYING;
    }
    if (motion == PLAYING) {
        double at = fmax(clock - began, rest), end = until ?: open_plan.duration;
        if (at < end) return at;
        halt(end);
    }
    return rest;
}

void lens_play(bool on) {
    if (!open_take() || on == (motion != STILL)) return;
    if (on) begin(); else halt(now());
}

double play_unheard(double at, double end) {
    [player pause];
    rest = at, until = end, motion = PLAYING;
    double clock = CACurrentMediaTime();
    began = clock - at;
    return clock;
}

void lens_seek(double at) {
    slip.off = slip.speed = 0;
    rest = fmin(fmax(at, 0), open_plan.duration);
    if (motion != STILL) begin();
}

// Goes over to other sound once there is some, as when the voice is clean or the song was listened to, and back
// when it is not wanted any more. What only gets louder or softer does so while it plays.
static void follow_sound(void) {
    if (sound_stale || until) return;
    if (track_for(open_plan, take, TRACK_MIC) != playing_mic || song_for(open_plan, take) != playing_song || ![laid_overs(open_plan) isEqual:playing_overs]) {
        sound_stale = true;
        if (motion != STILL) rest = now(), begin();
    } else if (mix_stale || (playing_song && speaking(open_plan, take) != heeded)) {
        mix_stale = false;
        heeded = playing_song ? speaking(open_plan, take) : nil;
        AVMutableAudioMix *mix;
        cut_sound(open_plan, take, &mix, NULL);
        player.currentItem.audioMix = mix;
    }
}

void lens_cut(const Cut *cuts, size_t n, float system, float mic) {
    double at = now();
    Plan *old = open_plan, *p = changed();
    p->cuts = [NSData dataWithBytes:cuts length:n * sizeof *cuts];
    p->volume[TRACK_SYSTEM] = system;
    p->volume[TRACK_MIC] = mic;
    if (![p->cuts isEqual:old->cuts]) {
        sound_stale = true;
        cut_at = CACurrentMediaTime();
        rest = fmin(at, p.duration);
        if (motion != STILL) begin();
    } else {
        mix_stale = true;
    }
}

void lens_music(Bytes path, size_t n, float level) {
    NSString *file = text(path, n);
    Plan *p = changed();
    p->level = level;
    if (!n) p->song = nil;
    else if (![p->song.path isEqual:file]) p->song = song_at(file);
    mix_stale = true;
}

void lens_overs(const Over *list, size_t n) {
    NSMutableArray *spokes = [NSMutableArray array];
    for (size_t i = 0; i < n; i++) [spokes addObject:[Spoke number:list[i].n]];
    Plan *p = changed();
    p->overs = [NSData dataWithBytes:list length:n * sizeof *list];
    p->spokes = spokes;
    mix_stale = true;
}

void lens_song(Job *out) { *out = open_plan->song.job; }

void lens_clicks(const double *at, size_t n) {
    changed()->clicks = [NSData dataWithBytes:at length:n * sizeof *at];
    sound_stale = true;
    if (motion != STILL) rest = now(), begin();
}

void lens_clean(bool on) {
    if (on == open_plan->clean) return;
    changed()->clean = on;
    if (on && open_take()) [take->voice again];
}

void lens_cleaned(Job *out) {
    *out = open_take() && open_plan->clean ? take->voice.job : (Job) {};
}

void lens_player(Play *out) {
    if (open_take()) follow_sound();
    out->at = now();
    out->playing = motion != STILL;
    out->ready = take != nil;
}

void lens_matte(Job *out) {
    *out = open_take() && open_plan->style.cam_back && take->matte ? take->matte.job : (Job) {};
}

size_t lens_faces(uint64_t from, Face *out, size_t cap) {
    if (!open_take()) return 0;
    [take->faces look];
    return [take->faces rows:from into:out cap:cap];
}

void lens_faced(Job *out) {
    *out = (Job) { .phase = opening && !opening.over ? WORKING : IDLE };
    if (!open_take() || !take->faces) return;
    [take->faces look];
    *out = take->faces.job;
}

static simd_float2 slipped(double clock, simd_float2 *speed) {
    const double w = 2 * M_PI / 0.9;
    float t = clock - slip.since, left = exp(-w * t);
    simd_float2 push = slip.speed + (float)w * slip.off, at = (slip.off + push * t) * left;
    *speed = (slip.speed - (float)w * push * t) * left;
    // Less than a tenth of a pixel of a camera picture.
    return simd_length(at) < 5e-5f ? 0 : at;
}

void lens_frames(const Frame *frames, size_t n, uint32_t fps) {
    double clock = CACurrentMediaTime(), at = now();
    Frame was = open_plan.count ? ((const Frame *)open_plan->frames.bytes)[[open_plan at:at]] : (Frame) {};
    Plan *p = changed();
    p->frames = [NSData dataWithBytes:frames length:n * sizeof *frames];
    p->fps = fps;
    if (!n) return;
    Frame is = frames[[p at:at]];
    simd_float2 speed, off = slipped(clock, &speed) + simd_make_float2(was.cam_dx - is.cam_dx, was.cam_dy - is.cam_dy);
    // Another moment of the take is a cut, and a camera that was not there has nothing to glide from.
    bool same = fabs(was.src - is.src) < 0.05 && was.cam_alpha > 0;
    slip = (typeof(slip)) { same ? off : 0, same ? speed : 0, clock };
}

// The preview.

static CVPixelBufferRef blank(Stream *s, uint32_t w, uint32_t h) {
    if (!s->pool || w != s->w || h != s->h) {
        CVPixelBufferPoolRelease(s->pool);
        s->pool = NULL;
        NSDictionary *attrs = @{ (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA), (id)kCVPixelBufferWidthKey: @(w), (id)kCVPixelBufferHeightKey: @(h),
                                 (id)kCVPixelBufferIOSurfacePropertiesKey: @{}, (id)kCVPixelBufferMetalCompatibilityKey: @YES };
        CVPixelBufferPoolCreate(NULL, NULL, (__bridge CFDictionaryRef)attrs, &s->pool);
        s->w = w, s->h = h;
    }
    CVPixelBufferRef b = NULL;
    CVPixelBufferPoolCreatePixelBuffer(NULL, s->pool, &b);
    return b;
}

// The newest picture that is done, or 0.
static uint64_t hand_over(Stream *s) {
    for (int i = s->drawings - 1; i >= 0; i--) {
        if (s->drawing[i].work.status < MTLCommandBufferStatusCompleted) continue;
        CVPixelBufferRelease(s->handed[1]);
        s->handed[1] = s->handed[0];
        s->handed[0] = s->drawing[i].buffer;
        for (int k = 0; k < i; k++) CVPixelBufferRelease(s->drawing[k].buffer);
        s->drawings -= i + 1;
        for (int k = 0; k < MOST_DRAWING; k++) s->drawing[k] = k < s->drawings ? s->drawing[k + i + 1] : (Drawing) {};
        return (uint64_t)s->handed[0];
    }
    return 0;
}

static double gap(Film *f, uint32_t a, uint32_t b) { return fabs(f->samples[f->order[a]].pts - f->samples[f->order[b]].pts); }

// Asks for the pictures around `t` and picks the ones to draw there. Under a scrub that outruns the
// decoder they are the closest there are. False after a leap to where nothing is decoded yet, so that
// the last picture stays.
static bool pick(double t) {
    Film *films[] = { take->screen, take->camera };
    double shift[] = { 0, take->cam_start }, dt = 1.0 / open_plan->fps;
    bool still = motion == STILL;
    const Frame *frame = (const Frame *)open_plan->frames.bytes + [open_plan at:t];
    for (int i = 0; i < 2; i++) {
        if (!lanes[i]) continue;
        // A person who is to be cut out is not shown before there is a mask for it.
        bool cut = i == 1 && open_plan->style.cam_back && frame->cam_alpha > 0;
        uint32_t list[16], n = still ? 3 : 16;
        n = coming(open_plan, films[i], shift[i], t, dt, 3 * n, list, n);
        // Behind a still playhead too: decoding passes them anyway, and a scrub may go back.
        if (still) for (uint32_t back = 1; back <= 4 && back <= list[0]; back++) list[n++] = list[0] - back;
        [lanes[i] want:list count:n];
        if (cut) {
            [take->matte make];
            [masks want:list count:n from:lanes[1]];
        }
        Still *p = [lanes[i] look:list[0]];
        if (p && cut && ![masks put:p]) p = nil;
        if (!p && still) {
            const double close = 1.5;
            p = [lanes[i] nearest:list[0]];
            if (p && cut && ![masks put:p]) p = nil;
            if (shown[i] && (!cut || [masks put:shown[i]]) && (!p || gap(films[i], shown[i]->at, list[0]) < gap(films[i], p->at, list[0]))) p = shown[i];
            if (!p || gap(films[i], p->at, list[0]) > close) return false;
        }
        if (p) shown[i] = p;
        else if (!shown[i] || (cut && ![masks put:shown[i]])) return false;
    }
    return true;
}

uint64_t lens_preview(uint32_t w, uint32_t h) {
    if (!open_take() || open_plan.count == 0) return 0;
    // Ready before anybody presses play, but not at every step of a trim.
    if (motion == STILL && CACurrentMediaTime() - cut_at > 0.25) prepare_sound();
    double t = now();
    // This picture is handed over at the next call, about one display frame from now.
    if (motion == PLAYING) t += 1.0 / 60;
    if (composed.drawings < MOST_DRAWING && pick(t)) {
        simd_float2 speed;
        renderer->slip = slipped(CACurrentMediaTime(), &speed);
        Drawn d = { edition, [open_plan at:t], shown[0]->at, shown[1] ? shown[1]->at : 0, open_plan->image.texture != nil, w, h, renderer->slip };
        if (memcmp(&d, &drawn, sizeof d)) {
            drawn = d;
            CVPixelBufferRef buffer = blank(&composed, w, h);
            id<MTLCommandBuffer> work = [renderer->queue commandBuffer];
            [renderer draw:d.frame / (double)open_plan->fps every:1.0 / open_plan->fps plan:open_plan take:take screen:shown[0] camera:shown[1]
                      into:plane_texture(buffer, 0, MTLPixelFormatBGRA8Unorm) on:work];
            [work commit];
            composed.drawing[composed.drawings++] = (Drawing) { buffer, work };
        }
    }
    return hand_over(&composed);
}

Still *shown_screen(void) { return shown[0]; }

uint64_t lens_whole(uint32_t w, uint32_t h, const Veil *veils, size_t n) {
    if (!shown[0]) return 0;
    NSData *list = [NSData dataWithBytes:veils length:n * sizeof *veils];
    bool same = whole.w == w && whole.h == h && whole_at == shown[0]->at && [list isEqual:whole_veils];
    if (!same && whole.drawings < MOST_DRAWING) {
        if (!whole_renderer) whole_renderer = [Renderer new];
        // Covers go by the second the preview shows.
        Plan *p = bare_plan(open_plan.count ? ((const Frame *)open_plan->frames.bytes)[drawn.frame].src : 0, take->screen, (float)w / h);
        p->veils = list;
        CVPixelBufferRef buffer = blank(&whole, w, h);
        id<MTLCommandBuffer> work = [whole_renderer->queue commandBuffer];
        [whole_renderer draw:0 every:1 plan:p take:take screen:shown[0] camera:nil into:plane_texture(buffer, 0, MTLPixelFormatBGRA8Unorm) on:work];
        [work commit];
        whole.drawing[whole.drawings++] = (Drawing) { buffer, work };
        whole_at = shown[0]->at;
        whole_veils = list;
    }
    return hand_over(&whole);
}

// A still.

static bool write_picture(CVPixelBufferRef b, NSString *path) {
    CVPixelBufferLockBaseAddress(b, kCVPixelBufferLock_ReadOnly);
    size_t w = CVPixelBufferGetWidth(b), h = CVPixelBufferGetHeight(b);
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef c = CGBitmapContextCreate(CVPixelBufferGetBaseAddress(b), w, h, 8, CVPixelBufferGetBytesPerRow(b), space, (uint32_t)kCGImageAlphaNoneSkipFirst | kCGBitmapByteOrder32Little);
    CGImageRef image = CGBitmapContextCreateImage(c);
    CGImageDestinationRef file = CGImageDestinationCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path], (__bridge CFStringRef)([path hasSuffix:@".jpg"] ? UTTypeJPEG : UTTypePNG).identifier, 1, NULL);
    bool ok = false;
    if (file) {
        CGImageDestinationAddImage(file, image, NULL);
        ok = CGImageDestinationFinalize(file);
        CFRelease(file);
    }
    CGImageRelease(image);
    CGContextRelease(c);
    CGColorSpaceRelease(space);
    CVPixelBufferUnlockBaseAddress(b, kCVPixelBufferLock_ReadOnly);
    return ok;
}

bool lens_still(double at, uint32_t w, uint32_t h, Bytes path, size_t n) {
    dispatch_sync(loading(), ^{});
    if (!open_take() || open_plan.count == 0) return false;
    Feed *feed = [[Feed alloc] initWithPlan:open_plan take:take every:1];
    Still *screen, *camera;
    bool ok = [feed at:at screen:&screen camera:&camera];
    [feed stop];
    if (!ok) {
        lens_fail("This moment of the recording cannot be read.");
        return false;
    }
    CVPixelBufferRef buffer = blank(&composed, w, h);
    id<MTLCommandBuffer> work = [renderer->queue commandBuffer];
    renderer->slip = 0;
    [renderer draw:at every:1.0 / open_plan->fps plan:open_plan take:take screen:screen camera:camera into:plane_texture(buffer, 0, MTLPixelFormatBGRA8Unorm) on:work];
    [work commit];
    [work waitUntilCompleted];
    NSString *file = text(path, n);
    ok = write_picture(buffer, file);
    if (!ok) lens_fail([NSString stringWithFormat:@"“%@” could not be saved in “%@”.", file.lastPathComponent, file.stringByDeletingLastPathComponent.lastPathComponent].UTF8String);
    CVPixelBufferRelease(buffer);
    return ok;
}

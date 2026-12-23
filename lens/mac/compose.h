// What the compositing half shares between its files.
#pragma once
#define Style MacStyle // MacTypes.h has a `Style` of its own
#import <AVFoundation/AVFoundation.h>
#import <Accelerate/Accelerate.h>
#import <AppKit/AppKit.h>
#import <Metal/Metal.h>
#import <VideoToolbox/VideoToolbox.h>
#undef Style
#import "compose_types.h"
#import "lens.h"

// The constants of lens.blood and reel/frame.blood that this half reads.
enum { BG_COLOR, BG_MESH, BG_IMAGE, BG_SILK, BG_WAVES, BG_RAYS, BG_PETALS };
enum { IDLE = 0, FINISHING = 4, DONE = 5, FAILED = 6, WORKING = 7 };
enum { HEVC, H264, PRORES, GIF };
enum { TRACK_SYSTEM, TRACK_MIC };
enum { NOT_YET = -1, NO_MORE = -2 };
enum { CAM_KEEP, CAM_BLUR, CAM_REMOVE };

// film.m: moving pictures.

// One decoded picture and the textures that read it. The GPU reads the buffer itself, so whoever
// draws a picture keeps it until the drawing is done.
@interface Still : NSObject {
@public
    uint32_t at;             // Its place in presentation order.
    id<MTLTexture> plane[2]; // Luma and chroma, or RGB.
    Source source;
    CVPixelBufferRef buffer; // What the textures read. NULL when they are all there is.
    Still *mask;             // Of a camera picture, once somebody needs it: where the person is.
}
- (instancetype)initWithBuffer:(CVPixelBufferRef)buffer at:(uint32_t)at;
// Of linear sRGB with premultiplied alpha.
- (instancetype)initWithTexture:(id<MTLTexture>)texture;
@end

typedef struct {
    double pts;              // Seconds on the asset's timeline.
    int64_t offset;
    uint32_t size;
    uint32_t key;            // Where decoding has to begin to reach this one.
    uint32_t shown;          // Its place in presentation order.
    uint32_t format;         // Which of the film's it has.
} Sample;

// The video track of a file: where every compressed picture lies. Never changes once loaded.
@interface Film : NSObject {
@public
    int fd;
    NSArray *formats;        // `CMVideoFormatDescriptionRef`. More than one when recordings were joined.
    uint32_t count;
    Sample *samples;         // In decode order.
    uint32_t *order;         // Decode place of each picture, in presentation order.
    double duration;
    simd_float2 size;
}
// Blocks. Nil when the file has no readable video.
- (instancetype)initWithAsset:(AVURLAsset *)asset;
// The picture on screen at `seconds`, held at both ends.
- (uint32_t)at:(double)seconds;
// Whether that picture was taken about then. A camera that was unplugged leaves a hole.
- (bool)covers:(double)seconds;
@end

enum { MOST_WANTED = 32 };

// Decodes one film ahead of whoever watches it.
@interface Lane : NSObject
- (instancetype)initWithFilm:(Film *)film;
// The pictures to have ready, most urgent first, up to `MOST_WANTED`. Anything else is let go.
- (void)want:(const uint32_t *)list count:(uint32_t)n;
// The picture, or nil while it is not decoded. Never waits.
- (Still *)look:(uint32_t)at;
// The closest picture to `at` there is, which may be one asked for a moment ago. Only from before it with a
// `side` of -1, only from after it with 1. Nil when there is none.
- (Still *)nearest:(uint32_t)at side:(int)side;
// Waits for a picture that was asked for. Nil when it cannot be decoded or the lane was stopped.
- (Still *)wait:(uint32_t)at;
- (void)stop;
@end

// take.m: what is open.

// voice.m

// The microphone of a take, cleaned and evened out.
@interface Voice : NSObject
@property (atomic, readonly) AVAssetTrack *track; // Nil until it is made.
@property (atomic, readonly) Job job;
// `track` is the microphone as recorded. Blocks for a moment when the voice was made before.
+ (instancetype)of:(AVAssetTrack *)track in:(NSString *)folder;
// Starts making it, the first time.
- (void)make;
// The same, and once more after it failed.
- (void)again;
// Waits until it is made or cannot be, or `*stop` is set.
- (void)wait:(_Atomic bool *)stop;
@end

// A sound track as it plays: from second 0, with silence where nothing was recorded. 48 kHz, interleaved.
@interface Tap : NSObject {
@public
    bool torn;                 // The recording could not be read to its end.
}
- (instancetype)initWithTrack:(AVAssetTrack *)track channels:(int)count;
// All tracks of `all` at once. It has no others than sound.
- (instancetype)initWithSound:(AVAsset *)all channels:(int)count;
// The next `n` samples of each channel, silent after the last.
- (void)pour:(float *)out count:(size_t)n;
@end

// The sound tracks of a file. Blocks.
NSArray<AVAssetTrack *> *heard(AVAsset *asset);
// The two filters of ITU-R BS.1770 for sound at 48 kHz.
vDSP_biquad_Setup weighting(void);
// Loudness in LUFS of a mean square after them, and the integrated loudness of `beats` hundredths of a second.
double lufs(double power);
double integrated(const float *power, size_t beats);

// song.m

// A song to lie under the video. It is listened to once, in the background.
@interface Song : NSObject
@property (readonly) NSString *path;
@property (atomic, readonly) Job job;
// Without the silence at both ends. 0 until it was listened to.
@property (readonly) double seconds;
- (instancetype)initWithFile:(NSString *)path;
// Copies the song at `from` there first. Nothing is left at `path` when that fails or it has no sound.
- (instancetype)initWithFile:(NSString *)path from:(NSString *)from;
// Waits until it was listened to or cannot be, or `*stop` is set.
- (void)wait:(_Atomic bool *)stop;
@end

// The one that was brought there last, or one of its own.
Song *song_at(NSString *path);

// matte.m

// Where the person is in every picture of a camera film.
@interface Matte : NSObject {
@public
    Film *camera;
}
@property (atomic, readonly) Film *film; // The masks, one for each picture. Nil until they are all made.
@property (atomic, readonly) Job job;
// Blocks for a moment when the masks were made before.
- (instancetype)initWithCamera:(Film *)camera folder:(NSString *)folder;
// Starts making the film, the first time. It ends early when the matte is let go.
- (void)make;
// Waits until it is made or cannot be, or `*stop` is set.
- (void)wait:(_Atomic bool *)stop;
@end

// The masks that one watcher of the camera needs: from the film, or made one by one until it is there.
@interface Masks : NSObject
- (instancetype)initWithMatte:(Matte *)matte;
// The masks to have ready, most urgent first, for the pictures that `pictures` holds of these.
- (void)want:(const uint32_t *)list count:(uint32_t)n from:(Lane *)pictures;
// Puts its mask on a picture. False while there is none yet. Never waits.
- (bool)put:(Still *)picture;
// Waits for it.
- (void)wait:(Still *)picture;
- (void)stop;
@end

// Cuts the person out of the camera. Keeps the last result, for the screen moves more often.
@interface Cutter : NSObject
// `camera` has its mask. `back` is `CAM_BLUR` or `CAM_REMOVE`.
- (Still *)cut:(Still *)camera how:(uint32_t)back on:(id<MTLCommandBuffer>)work;
@end

// face.m

// Where the face is, a few times a second all through a camera film.
@interface Faces : NSObject
@property (atomic, readonly) Job job;
// `start` is the take's `cam_start`. Blocks for a moment when somebody looked before.
- (instancetype)initWithCamera:(Film *)camera start:(double)start folder:(NSString *)folder;
// Starts looking, the first time. It ends early when this is let go.
- (void)look;
// Copies what is found so far from row `from` on, oldest first. Returns how many rows that were.
- (size_t)rows:(uint64_t)from into:(Face *)out cap:(size_t)cap;
@end

// Vision's search for faces, on the GPU.
@class VNDetectFaceRectanglesRequest;
VNDetectFaceRectanglesRequest *face_request(void);

// search.m and crowd.m

// The rows of a screen are compared in bands this high, about half a line of text on a Retina screen.
enum { BAND = 16 };
// Pictures narrower than this come from a display with one pixel to a point.
enum { FINE = 2560 };

// What a `Row` says about the place where a face was, instead of a millisecond. See reel/hide.blood.
enum : uint32_t { WENT = UINT32_MAX - 2, BARE, LEFT };

// Finds every face on a screen, however small.
@interface Crowd : NSObject
// A `Row` for each face, or nil when that failed. It looks only at what reaches into the bands that `changed` names,
// and remembers the rest from the look before. They changed since second `a`. `screen` is 420f and locked for reading.
- (NSData *)look:(CVPixelBufferRef)screen in:(const bool *)changed since:(double)a error:(NSError **)error;
@end

// A pointer picture.
typedef struct {
    simd_float4 rect;        // From tip to top left, then size, in points.
    simd_float2 texels;
} Cursor;

// Everything read from a take's folder. Never changes once loaded.
@interface Take : NSObject {
@public
    AVURLAsset *asset;       // `screen.mov`. Its tracks do not keep it alive.
    Film *screen;
    Film *camera;            // Nil without one.
    double cam_start;
    AVAssetTrack *sound[2];  // By `TRACK_SYSTEM`, `TRACK_MIC`, as recorded. Nil without one.
    Voice *voice;            // Nil without a microphone.
    Matte *matte;            // Nil without a camera.
    Faces *faces;            // The same.
    NSArray<id<MTLTexture>> *cursors;
    NSData *cursor_shapes;   // A `Cursor` for each.
}
- (instancetype)initWithFolder:(NSString *)folder camStart:(double)start system:(bool)system mic:(bool)mic;
@end

// A backdrop picture. Its texture is nil until the file is read.
@interface Image : NSObject
@property (atomic) id<MTLTexture> texture;
@end

// Seconds.
typedef struct { double a, b; } Spell;

// How loud a track is all through the take, and where somebody speaks in it. Worked out once, in the background.
@interface Wave : NSObject
@property (atomic, readonly) NSData *peaks; // Of each hundredth of a second, 0..1. Nil until all here is known.
@property (readonly) NSData *spoken;        // A `Spell` for each run of words, in source seconds.
@property (readonly) double voice;          // LUFS of those as they play from both speakers.
// `take` is nil for a track that is not of one.
+ (instancetype)of:(AVAssetTrack *)track in:(Take *)take;
// Waits until it is known, or `*stop` is set.
- (void)wait:(_Atomic bool *)stop;
@end

// over.m

// The sound of a voice-over of the open take. It is listened to once, in the background.
@interface Spoke : NSObject
@property (atomic, readonly) AVAssetTrack *track; // Nil until it was listened to,
@property (atomic, readonly) bool lost;           // and for good when it cannot be read.
@property (readonly) Wave *wave;                  // Known once there is a track.
// Main thread only.
+ (instancetype)number:(uint32_t)n;
- (void)wait:(_Atomic bool *)stop;
@end

// The edit as it is now. A new one is made for every change, so an export keeps the one it began with.
@interface Plan : NSObject <NSCopying> {
@public
    NSData *frames;
    uint32_t fps;
    NSData *cuts;
    float volume[2];
    bool clean;
    Song *song;              // Nil without one.
    float level;             // Of the song.
    NSData *clicks;          // Source seconds, rising, of the clicks that are heard.
    NSData *overs;           // Of `Over`, in order and apart,
    NSArray<Spoke *> *spokes; // with the sound of each.
    Style style;
    Image *image;
    NSData *veils;
    NSData *labels;          // Of `Text`, pointing into `words`.
    NSData *beats;           // Of `Beat`, the same.
    NSData *words;
    CaptionStyle lettering;
    NSData *callouts;        // Of `Callout`, pointing into `said`.
    NSData *said;
}
- (uint32_t)count;
- (double)duration;
// Whether the person is cut out of the camera anywhere.
- (bool)cuts_out;
// How many pictures a file at `fps` has. The last may stand a little longer than the video, never shorter.
- (int64_t)pictures:(uint32_t)fps;
// The frame shown at output second `t`, held at both ends.
- (uint32_t)at:(double)t;
// Seconds of the take that pass in one second of the video at output second `t`.
- (double)speedAt:(double)t;
// Whether the video runs on from output second `a` to `b` with nothing cut out between them.
- (bool)runsOn:(double)a to:(double)b;
@end

// The track that plays for `TRACK_SYSTEM` or `TRACK_MIC`: the clean voice where the plan asks for it and it
// is there. Nil when there is none.
AVAssetTrack *track_for(Plan *plan, Take *take, int track);
// The take's sound cut and stretched as the plan says, and the mix that sets its loudness. Nil when
// there is none, or with an error when it cannot be read.
AVMutableComposition *cut_sound(Plan *plan, Take *take, AVMutableAudioMix **mix, NSError **error);

// song.m

// The track that speaks over the song: the microphone, or without one the Mac's sound. Nil when neither is heard.
AVAssetTrack *speaker(Plan *plan, Take *take);
// How it speaks. While that is not known of the clean voice it is that of the voice as recorded.
Wave *speaking(Plan *plan, Take *take);
// The song's track once it can be laid under the video: it was listened to, and so was who speaks over it.
AVAssetTrack *song_for(Plan *plan, Take *take);
// Lays it into `out`, and its loudness from the first to the last second into `inputs`.
bool lay_song(Plan *plan, Take *take, AVMutableComposition *out, NSMutableArray *inputs, NSError **error);
// Of `Spell`: `words` that are in order, without the pauses that are too short to come back in.
NSData *talk(NSData *words);
// How far what lies under such words has gone down for them at output second `t`, 0 to 1, and where that bends.
double way(NSData *talk, double t);
void way_bends(NSData *talk, void (^bend)(double));

// over.m

// Whether what is laid is still the same, but for how loud it is.
NSArray *laid_overs(Plan *plan);
// Of `Spell`: when voice-overs say something, in output seconds.
NSData *over_words(Plan *plan);
// Sets the loudness of a track of the take so that it leaves room for them, and dips at the output seconds `dips`.
void make_room(Plan *plan, int track, float volume, NSData *dips, AVMutableAudioMixInputParameters *input);
bool lay_overs(Plan *plan, AVMutableComposition *out, NSMutableArray *inputs, NSError **error);
NSString *over_folder(void);
double sound_seconds(NSURL *file);
void forget_over(uint32_t n);
void forget_overs(void);

// speak.m

// What `lens_over_wave` says of the voice-over that is being spoken, or was last. 0 for any other.
size_t speech_wave(uint32_t n, float *out, size_t cap);
void forget_speech(void);

// click.m

// Lays the sound of a mouse button where a click is seen.
bool lay_clicks(Plan *plan, AVMutableComposition *out, NSMutableArray *inputs, NSError **error);

// compose.m: the renderer.

id<MTLDevice> gpu(void);
// Compiles the shaders everything needs. Blocks.
void warm_up(void);
id<MTLComputePipelineState> kernel_state(NSString *name);
id<MTLRenderPipelineState> draw_state(NSString *name, MTLPixelFormat format);
id<MTLTexture> private_texture(MTLPixelFormat format, NSUInteger w, NSUInteger h, bool mips);
// Reads plane `plane` of an IOSurface-backed buffer without a copy.
id<MTLTexture> plane_texture(CVPixelBufferRef buffer, size_t plane, MTLPixelFormat format);
// A picture file at up to 4096 pixels a side, or nil.
id<MTLTexture> load_image(NSString *path);
// The pointer pictures in `folder`, each with its shadow, and the standard arrow after the last.
NSArray<id<MTLTexture>> *load_cursors(NSString *folder, NSMutableData *shapes);

@interface Renderer : NSObject {
@public
    id<MTLCommandQueue> queue;
    simd_float2 slip;        // Added to every frame's `cam_dx` and `cam_dy`.
}
// Draws output second `t` into `out`: BGRA8 or RGBA8 dithered, or RGBA16Float with the share of
// backdrop in its alpha. `dt` is the time between the pictures of this output, which is how long the
// shutter can stay open.
- (void)draw:(double)t every:(double)dt plan:(Plan *)plan take:(Take *)take screen:(Still *)screen
      camera:(Still *)camera into:(id<MTLTexture>)out on:(id<MTLCommandBuffer>)work;
@end

// player.m: the picture of the screen that the preview shows, or nil before the first.
Still *shown_screen(void);

// edges.m
void stop_edges(void);

// ink.m: what is drawn over the picture.

// Once in some ten thousand times macOS has no system font, and has it when it is asked again.
NSFont *system_font(double size, NSFontWeight weight);

// Fills in what `shot` says about the covers around source second `src` and returns their `Box`es, or
// nil without any. `weave` gets the colours of the hidden ones.
id<MTLBuffer> lay_covers(Plan *plan, Film *film, double src, double speed, Shot *shot, Still *screen, id<MTLCommandBuffer> work, id<MTLBuffer> *weave);

// The same for the loupes. The shutter opened at source second `was` and closed at `src`.
id<MTLBuffer> lay_loupes(Plan *plan, double was, double src, double speed, Shot *shot);

// Draws captions and pressed keys, and keeps the ones it laid out.
@interface Ink : NSObject
// Finds the fonts, which the first text would otherwise wait for.
+ (void)warmUp;
// Draws those of frame `i` with the pipeline `ink` already set.
- (void)draw:(Plan *)plan frame:(long)i size:(simd_float2)size on:(id<MTLRenderCommandEncoder>)e;
@end

// Where the caption of frame `i` stands in a video of `size`, as left, top, width and height. False without one.
bool caption_in(Plan *plan, long i, simd_float2 size, simd_float4 *box);

// callout.m

// Words and arrows on the picture, and what is laid out of them.
@interface Callouts : NSObject
// Finds the fonts and compiles the shaders, which the first word would otherwise wait for.
+ (void)warmUp;
// Those that show at source second `src`, premultiplied and as large as the canvas, or nil when none do. The
// camera moved over them as `shot` says. As long as nothing about them changes it is the same picture.
- (id<MTLTexture>)draw:(Plan *)plan at:(double)src speed:(double)speed over:(const Shot *)shot on:(id<MTLCommandBuffer>)work;
@end

// Both pictures of any output second, decoded ahead in the order they will be asked for.
@interface Feed : NSObject {
@public
    Plan *plan;
    Take *take;
}
// `dt` is the time from one asked for second to the next.
- (instancetype)initWithPlan:(Plan *)plan take:(Take *)take every:(double)dt;
// Blocks. `camera` is nil without one. False when nothing could be decoded or the feed was stopped.
- (bool)at:(double)t screen:(Still **)screen camera:(Still **)camera;
- (void)stop;
@end

// Lists up to `n` different pictures of `film` that output seconds `t`, `t + dt`, ... show, `shift`
// seconds into it. Looks at most `far` steps ahead.
uint32_t coming(Plan *plan, Film *film, double shift, double t, double dt, uint32_t far, uint32_t *list, uint32_t n);

// player.m

// A take on its way in. The loading queue fills it, everyone else looks.
@interface Opening : NSObject
@property (atomic) Take *take;
@property (atomic) bool over; // `take` is there, or there will be none
@property NSString *folder;
@end

// What is open. Main thread only.
extern Opening *opening;
extern Plan *open_plan;
// The open take once it is loaded.
Take *open_take(void);
// Plays output seconds `at` to `end` without a sound. Returns the host second at which `at` is seen.
double play_unheard(double at, double end);
// Where files are opened, in the order they were asked for.
dispatch_queue_t loading(void);
NSString *text(Bytes bytes, size_t n);

// strip.m

void stop_strip(void);
// The picture of `film` at `src` and nothing else, filling a canvas of this shape. Its only frame is at 0.
Plan *bare_plan(double src, Film *film, float aspect);

// gif.m

// Renders `feed` as a GIF. Blocks. False when `*stop` was set or `file` could not be written.
bool write_gif(Feed *feed, const Export *e, FILE *file, _Atomic float *progress, _Atomic bool *stop);

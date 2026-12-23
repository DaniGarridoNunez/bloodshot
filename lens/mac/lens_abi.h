#ifndef LENS_ABI_H
#define LENS_ABI_H
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct Event {
    double t;
    float x;
    float y;
    uint32_t kind;
    uint32_t arg;
} Event;
_Static_assert(sizeof(Event) == 24, "Event: size");
_Static_assert(_Alignof(Event) == 8, "Event: align");
_Static_assert(offsetof(Event, t) == 0, "Event.t: offset");
_Static_assert(offsetof(Event, x) == 8, "Event.x: offset");
_Static_assert(offsetof(Event, y) == 12, "Event.y: offset");
_Static_assert(offsetof(Event, kind) == 16, "Event.kind: offset");
_Static_assert(offsetof(Event, arg) == 20, "Event.arg: offset");

typedef struct Frame {
    double src;
    float zoom;
    float cx;
    float cy;
    float cur_x;
    float cur_y;
    float cur_scale;
    float cur_alpha;
    uint32_t shape;
    float ring_x;
    float ring_y;
    float ring_t;
    float cam_x;
    float cam_y;
    float cam_w;
    float cam_h;
    float cam_r;
    float cam_alpha;
    float cam_dx;
    float cam_dy;
    float cut_l;
    float cut_r;
    uint32_t zero;
} Frame;
_Static_assert(sizeof(Frame) == 96, "Frame: size");
_Static_assert(_Alignof(Frame) == 8, "Frame: align");
_Static_assert(offsetof(Frame, src) == 0, "Frame.src: offset");
_Static_assert(offsetof(Frame, zoom) == 8, "Frame.zoom: offset");
_Static_assert(offsetof(Frame, cx) == 12, "Frame.cx: offset");
_Static_assert(offsetof(Frame, cy) == 16, "Frame.cy: offset");
_Static_assert(offsetof(Frame, cur_x) == 20, "Frame.cur_x: offset");
_Static_assert(offsetof(Frame, cur_y) == 24, "Frame.cur_y: offset");
_Static_assert(offsetof(Frame, cur_scale) == 28, "Frame.cur_scale: offset");
_Static_assert(offsetof(Frame, cur_alpha) == 32, "Frame.cur_alpha: offset");
_Static_assert(offsetof(Frame, shape) == 36, "Frame.shape: offset");
_Static_assert(offsetof(Frame, ring_x) == 40, "Frame.ring_x: offset");
_Static_assert(offsetof(Frame, ring_y) == 44, "Frame.ring_y: offset");
_Static_assert(offsetof(Frame, ring_t) == 48, "Frame.ring_t: offset");
_Static_assert(offsetof(Frame, cam_x) == 52, "Frame.cam_x: offset");
_Static_assert(offsetof(Frame, cam_y) == 56, "Frame.cam_y: offset");
_Static_assert(offsetof(Frame, cam_w) == 60, "Frame.cam_w: offset");
_Static_assert(offsetof(Frame, cam_h) == 64, "Frame.cam_h: offset");
_Static_assert(offsetof(Frame, cam_r) == 68, "Frame.cam_r: offset");
_Static_assert(offsetof(Frame, cam_alpha) == 72, "Frame.cam_alpha: offset");
_Static_assert(offsetof(Frame, cam_dx) == 76, "Frame.cam_dx: offset");
_Static_assert(offsetof(Frame, cam_dy) == 80, "Frame.cam_dy: offset");
_Static_assert(offsetof(Frame, cut_l) == 84, "Frame.cut_l: offset");
_Static_assert(offsetof(Frame, cut_r) == 88, "Frame.cut_r: offset");
_Static_assert(offsetof(Frame, zero) == 92, "Frame.zero: offset");

#ifndef blood_f32x4_defined
#define blood_f32x4_defined
#if defined(__clang__)
typedef float blood_f32x4 __attribute__((ext_vector_type(4)));
#elif defined(__GNUC__)
typedef float blood_f32x4 __attribute__((vector_size(16)));
#elif defined(_MSC_VER) && defined(_M_ARM64)
#include <arm_neon.h>
typedef __n128 blood_f32x4;
#else
#error "blood_f32x4 requires Clang, GCC, or MSVC ARM64 vector ABI support"
#endif
#endif
typedef struct Style {
    blood_f32x4 card;
    blood_f32x4 bg0;
    blood_f32x4 bg1;
    blood_f32x4 bg2;
    blood_f32x4 bg3;
    blood_f32x4 bg4;
    blood_f32x4 cam_border_rgba;
    blood_f32x4 cam_uv;
    blood_f32x4 ring_rgba;
    blood_f32x4 cam_tone;
    blood_f32x4 crop;
    uint32_t bg_kind;
    float bg_seed;
    float bg_blur;
    float radius;
    float shadow;
    float motion_blur;
    float cur_pt;
    float cam_border;
    float cam_shadow;
    float cam_squircle;
    float ring;
    float aspect;
    uint32_t cam_back;
    float cam_color;
    float bezel;
} Style;
_Static_assert(sizeof(Style) == 240, "Style: size");
_Static_assert(_Alignof(Style) == 16, "Style: align");
_Static_assert(offsetof(Style, card) == 0, "Style.card: offset");
_Static_assert(offsetof(Style, bg0) == 16, "Style.bg0: offset");
_Static_assert(offsetof(Style, bg1) == 32, "Style.bg1: offset");
_Static_assert(offsetof(Style, bg2) == 48, "Style.bg2: offset");
_Static_assert(offsetof(Style, bg3) == 64, "Style.bg3: offset");
_Static_assert(offsetof(Style, bg4) == 80, "Style.bg4: offset");
_Static_assert(offsetof(Style, cam_border_rgba) == 96, "Style.cam_border_rgba: offset");
_Static_assert(offsetof(Style, cam_uv) == 112, "Style.cam_uv: offset");
_Static_assert(offsetof(Style, ring_rgba) == 128, "Style.ring_rgba: offset");
_Static_assert(offsetof(Style, cam_tone) == 144, "Style.cam_tone: offset");
_Static_assert(offsetof(Style, crop) == 160, "Style.crop: offset");
_Static_assert(offsetof(Style, bg_kind) == 176, "Style.bg_kind: offset");
_Static_assert(offsetof(Style, bg_seed) == 180, "Style.bg_seed: offset");
_Static_assert(offsetof(Style, bg_blur) == 184, "Style.bg_blur: offset");
_Static_assert(offsetof(Style, radius) == 188, "Style.radius: offset");
_Static_assert(offsetof(Style, shadow) == 192, "Style.shadow: offset");
_Static_assert(offsetof(Style, motion_blur) == 196, "Style.motion_blur: offset");
_Static_assert(offsetof(Style, cur_pt) == 200, "Style.cur_pt: offset");
_Static_assert(offsetof(Style, cam_border) == 204, "Style.cam_border: offset");
_Static_assert(offsetof(Style, cam_shadow) == 208, "Style.cam_shadow: offset");
_Static_assert(offsetof(Style, cam_squircle) == 212, "Style.cam_squircle: offset");
_Static_assert(offsetof(Style, ring) == 216, "Style.ring: offset");
_Static_assert(offsetof(Style, aspect) == 220, "Style.aspect: offset");
_Static_assert(offsetof(Style, cam_back) == 224, "Style.cam_back: offset");
_Static_assert(offsetof(Style, cam_color) == 228, "Style.cam_color: offset");
_Static_assert(offsetof(Style, bezel) == 232, "Style.bezel: offset");

typedef struct Face {
    double t;
    float x;
    float y;
    float w;
    float h;
} Face;
_Static_assert(sizeof(Face) == 24, "Face: size");
_Static_assert(_Alignof(Face) == 8, "Face: align");
_Static_assert(offsetof(Face, t) == 0, "Face.t: offset");
_Static_assert(offsetof(Face, x) == 8, "Face.x: offset");
_Static_assert(offsetof(Face, y) == 12, "Face.y: offset");
_Static_assert(offsetof(Face, w) == 16, "Face.w: offset");
_Static_assert(offsetof(Face, h) == 20, "Face.h: offset");

typedef struct Target {
    uint64_t id;
    uint32_t kind;
    uint32_t display;
    float x;
    float y;
    float w;
    float h;
    float scale;
    uint32_t zero;
    uint8_t name[96];
    uint8_t app[64];
} Target;
_Static_assert(sizeof(Target) == 200, "Target: size");
_Static_assert(_Alignof(Target) == 8, "Target: align");
_Static_assert(offsetof(Target, id) == 0, "Target.id: offset");
_Static_assert(offsetof(Target, kind) == 8, "Target.kind: offset");
_Static_assert(offsetof(Target, display) == 12, "Target.display: offset");
_Static_assert(offsetof(Target, x) == 16, "Target.x: offset");
_Static_assert(offsetof(Target, y) == 20, "Target.y: offset");
_Static_assert(offsetof(Target, w) == 24, "Target.w: offset");
_Static_assert(offsetof(Target, h) == 28, "Target.h: offset");
_Static_assert(offsetof(Target, scale) == 32, "Target.scale: offset");
_Static_assert(offsetof(Target, zero) == 36, "Target.zero: offset");
_Static_assert(offsetof(Target, name) == 40, "Target.name: offset");
_Static_assert(offsetof(Target, app) == 136, "Target.app: offset");

typedef struct Screen {
    uint64_t id;
    float x;
    float y;
    float w;
    float h;
    float free_x;
    float free_y;
    float free_w;
    float free_h;
} Screen;
_Static_assert(sizeof(Screen) == 40, "Screen: size");
_Static_assert(_Alignof(Screen) == 8, "Screen: align");
_Static_assert(offsetof(Screen, id) == 0, "Screen.id: offset");
_Static_assert(offsetof(Screen, x) == 8, "Screen.x: offset");
_Static_assert(offsetof(Screen, y) == 12, "Screen.y: offset");
_Static_assert(offsetof(Screen, w) == 16, "Screen.w: offset");
_Static_assert(offsetof(Screen, h) == 20, "Screen.h: offset");
_Static_assert(offsetof(Screen, free_x) == 24, "Screen.free_x: offset");
_Static_assert(offsetof(Screen, free_y) == 28, "Screen.free_y: offset");
_Static_assert(offsetof(Screen, free_w) == 32, "Screen.free_w: offset");
_Static_assert(offsetof(Screen, free_h) == 36, "Screen.free_h: offset");

typedef struct Device {
    uint8_t id[128];
    uint8_t name[96];
} Device;
_Static_assert(sizeof(Device) == 224, "Device: size");
_Static_assert(_Alignof(Device) == 1, "Device: align");
_Static_assert(offsetof(Device, id) == 0, "Device.id: offset");
_Static_assert(offsetof(Device, name) == 128, "Device.name: offset");

typedef struct Capture {
    uint64_t id;
    uint32_t kind;
    uint32_t fps;
    float x;
    float y;
    float w;
    float h;
    uint32_t system;
    uint32_t quiet;
    uint32_t mic;
    uint32_t bare;
} Capture;
_Static_assert(sizeof(Capture) == 48, "Capture: size");
_Static_assert(_Alignof(Capture) == 8, "Capture: align");
_Static_assert(offsetof(Capture, id) == 0, "Capture.id: offset");
_Static_assert(offsetof(Capture, kind) == 8, "Capture.kind: offset");
_Static_assert(offsetof(Capture, fps) == 12, "Capture.fps: offset");
_Static_assert(offsetof(Capture, x) == 16, "Capture.x: offset");
_Static_assert(offsetof(Capture, y) == 20, "Capture.y: offset");
_Static_assert(offsetof(Capture, w) == 24, "Capture.w: offset");
_Static_assert(offsetof(Capture, h) == 28, "Capture.h: offset");
_Static_assert(offsetof(Capture, system) == 32, "Capture.system: offset");
_Static_assert(offsetof(Capture, quiet) == 36, "Capture.quiet: offset");
_Static_assert(offsetof(Capture, mic) == 40, "Capture.mic: offset");
_Static_assert(offsetof(Capture, bare) == 44, "Capture.bare: offset");

typedef struct Rec {
    double elapsed;
    double cam_start;
    uint32_t phase;
    uint32_t w;
    uint32_t h;
    float scale;
    uint32_t cam_w;
    uint32_t cam_h;
    uint32_t dropped;
    uint32_t system;
    uint32_t mic;
    uint32_t zero;
} Rec;
_Static_assert(sizeof(Rec) == 56, "Rec: size");
_Static_assert(_Alignof(Rec) == 8, "Rec: align");
_Static_assert(offsetof(Rec, elapsed) == 0, "Rec.elapsed: offset");
_Static_assert(offsetof(Rec, cam_start) == 8, "Rec.cam_start: offset");
_Static_assert(offsetof(Rec, phase) == 16, "Rec.phase: offset");
_Static_assert(offsetof(Rec, w) == 20, "Rec.w: offset");
_Static_assert(offsetof(Rec, h) == 24, "Rec.h: offset");
_Static_assert(offsetof(Rec, scale) == 28, "Rec.scale: offset");
_Static_assert(offsetof(Rec, cam_w) == 32, "Rec.cam_w: offset");
_Static_assert(offsetof(Rec, cam_h) == 36, "Rec.cam_h: offset");
_Static_assert(offsetof(Rec, dropped) == 40, "Rec.dropped: offset");
_Static_assert(offsetof(Rec, system) == 44, "Rec.system: offset");
_Static_assert(offsetof(Rec, mic) == 48, "Rec.mic: offset");
_Static_assert(offsetof(Rec, zero) == 52, "Rec.zero: offset");

typedef struct Bubble {
    uint32_t w;
    uint32_t h;
    float radius;
    uint32_t squircle;
    uint32_t mirror;
    float crop;
} Bubble;
_Static_assert(sizeof(Bubble) == 24, "Bubble: size");
_Static_assert(_Alignof(Bubble) == 4, "Bubble: align");
_Static_assert(offsetof(Bubble, w) == 0, "Bubble.w: offset");
_Static_assert(offsetof(Bubble, h) == 4, "Bubble.h: offset");
_Static_assert(offsetof(Bubble, radius) == 8, "Bubble.radius: offset");
_Static_assert(offsetof(Bubble, squircle) == 12, "Bubble.squircle: offset");
_Static_assert(offsetof(Bubble, mirror) == 16, "Bubble.mirror: offset");
_Static_assert(offsetof(Bubble, crop) == 20, "Bubble.crop: offset");

typedef struct Cut {
    double a;
    double b;
    double speed;
} Cut;
_Static_assert(sizeof(Cut) == 24, "Cut: size");
_Static_assert(_Alignof(Cut) == 8, "Cut: align");
_Static_assert(offsetof(Cut, a) == 0, "Cut.a: offset");
_Static_assert(offsetof(Cut, b) == 8, "Cut.b: offset");
_Static_assert(offsetof(Cut, speed) == 16, "Cut.speed: offset");

typedef struct Veil {
    double a;
    double b;
    float x;
    float y;
    float w;
    float h;
    uint32_t kind;
    uint32_t zero;
} Veil;
_Static_assert(sizeof(Veil) == 40, "Veil: size");
_Static_assert(_Alignof(Veil) == 8, "Veil: align");
_Static_assert(offsetof(Veil, a) == 0, "Veil.a: offset");
_Static_assert(offsetof(Veil, b) == 8, "Veil.b: offset");
_Static_assert(offsetof(Veil, x) == 16, "Veil.x: offset");
_Static_assert(offsetof(Veil, y) == 20, "Veil.y: offset");
_Static_assert(offsetof(Veil, w) == 24, "Veil.w: offset");
_Static_assert(offsetof(Veil, h) == 28, "Veil.h: offset");
_Static_assert(offsetof(Veil, kind) == 32, "Veil.kind: offset");
_Static_assert(offsetof(Veil, zero) == 36, "Veil.zero: offset");

typedef struct Text {
    double a;
    double b;
    uint32_t from;
    uint32_t len;
    uint32_t kind;
    uint32_t zero;
} Text;
_Static_assert(sizeof(Text) == 32, "Text: size");
_Static_assert(_Alignof(Text) == 8, "Text: align");
_Static_assert(offsetof(Text, a) == 0, "Text.a: offset");
_Static_assert(offsetof(Text, b) == 8, "Text.b: offset");
_Static_assert(offsetof(Text, from) == 16, "Text.from: offset");
_Static_assert(offsetof(Text, len) == 20, "Text.len: offset");
_Static_assert(offsetof(Text, kind) == 24, "Text.kind: offset");
_Static_assert(offsetof(Text, zero) == 28, "Text.zero: offset");

typedef struct Beat {
    double a;
    uint32_t from;
    uint32_t zero;
} Beat;
_Static_assert(sizeof(Beat) == 16, "Beat: size");
_Static_assert(_Alignof(Beat) == 8, "Beat: align");
_Static_assert(offsetof(Beat, a) == 0, "Beat.a: offset");
_Static_assert(offsetof(Beat, from) == 8, "Beat.from: offset");
_Static_assert(offsetof(Beat, zero) == 12, "Beat.zero: offset");

typedef struct CaptionStyle {
    uint32_t letters;
    uint32_t rgb;
    float em;
    float wide;
    float side;
    float top;
    float bottom;
    float at;
    float cam_x;
    float cam_y;
    float cam_w;
    float cam_h;
} CaptionStyle;
_Static_assert(sizeof(CaptionStyle) == 48, "CaptionStyle: size");
_Static_assert(_Alignof(CaptionStyle) == 4, "CaptionStyle: align");
_Static_assert(offsetof(CaptionStyle, letters) == 0, "CaptionStyle.letters: offset");
_Static_assert(offsetof(CaptionStyle, rgb) == 4, "CaptionStyle.rgb: offset");
_Static_assert(offsetof(CaptionStyle, em) == 8, "CaptionStyle.em: offset");
_Static_assert(offsetof(CaptionStyle, wide) == 12, "CaptionStyle.wide: offset");
_Static_assert(offsetof(CaptionStyle, side) == 16, "CaptionStyle.side: offset");
_Static_assert(offsetof(CaptionStyle, top) == 20, "CaptionStyle.top: offset");
_Static_assert(offsetof(CaptionStyle, bottom) == 24, "CaptionStyle.bottom: offset");
_Static_assert(offsetof(CaptionStyle, at) == 28, "CaptionStyle.at: offset");
_Static_assert(offsetof(CaptionStyle, cam_x) == 32, "CaptionStyle.cam_x: offset");
_Static_assert(offsetof(CaptionStyle, cam_y) == 36, "CaptionStyle.cam_y: offset");
_Static_assert(offsetof(CaptionStyle, cam_w) == 40, "CaptionStyle.cam_w: offset");
_Static_assert(offsetof(CaptionStyle, cam_h) == 44, "CaptionStyle.cam_h: offset");

typedef struct Edge {
    float at;
    float from;
    float to;
    uint32_t upright;
} Edge;
_Static_assert(sizeof(Edge) == 16, "Edge: size");
_Static_assert(_Alignof(Edge) == 4, "Edge: align");
_Static_assert(offsetof(Edge, at) == 0, "Edge.at: offset");
_Static_assert(offsetof(Edge, from) == 4, "Edge.from: offset");
_Static_assert(offsetof(Edge, to) == 8, "Edge.to: offset");
_Static_assert(offsetof(Edge, upright) == 12, "Edge.upright: offset");

typedef struct Callout {
    double a;
    double b;
    float x;
    float y;
    float to_x;
    float to_y;
    float size;
    float wide;
    uint32_t from;
    uint32_t len;
    uint32_t rgb;
    uint32_t kind;
} Callout;
_Static_assert(sizeof(Callout) == 56, "Callout: size");
_Static_assert(_Alignof(Callout) == 8, "Callout: align");
_Static_assert(offsetof(Callout, a) == 0, "Callout.a: offset");
_Static_assert(offsetof(Callout, b) == 8, "Callout.b: offset");
_Static_assert(offsetof(Callout, x) == 16, "Callout.x: offset");
_Static_assert(offsetof(Callout, y) == 20, "Callout.y: offset");
_Static_assert(offsetof(Callout, to_x) == 24, "Callout.to_x: offset");
_Static_assert(offsetof(Callout, to_y) == 28, "Callout.to_y: offset");
_Static_assert(offsetof(Callout, size) == 32, "Callout.size: offset");
_Static_assert(offsetof(Callout, wide) == 36, "Callout.wide: offset");
_Static_assert(offsetof(Callout, from) == 40, "Callout.from: offset");
_Static_assert(offsetof(Callout, len) == 44, "Callout.len: offset");
_Static_assert(offsetof(Callout, rgb) == 48, "Callout.rgb: offset");
_Static_assert(offsetof(Callout, kind) == 52, "Callout.kind: offset");

typedef struct Block {
    float w;
    float h;
    float step;
    uint32_t carets;
} Block;
_Static_assert(sizeof(Block) == 16, "Block: size");
_Static_assert(_Alignof(Block) == 4, "Block: align");
_Static_assert(offsetof(Block, w) == 0, "Block.w: offset");
_Static_assert(offsetof(Block, h) == 4, "Block.h: offset");
_Static_assert(offsetof(Block, step) == 8, "Block.step: offset");
_Static_assert(offsetof(Block, carets) == 12, "Block.carets: offset");

typedef struct Caret {
    uint32_t at;
    uint32_t row;
    float x;
} Caret;
_Static_assert(sizeof(Caret) == 12, "Caret: size");
_Static_assert(_Alignof(Caret) == 4, "Caret: align");
_Static_assert(offsetof(Caret, at) == 0, "Caret.at: offset");
_Static_assert(offsetof(Caret, row) == 4, "Caret.row: offset");
_Static_assert(offsetof(Caret, x) == 8, "Caret.x: offset");

typedef struct Over {
    double at;
    double from;
    double length;
    float level;
    uint32_t n;
} Over;
_Static_assert(sizeof(Over) == 32, "Over: size");
_Static_assert(_Alignof(Over) == 8, "Over: align");
_Static_assert(offsetof(Over, at) == 0, "Over.at: offset");
_Static_assert(offsetof(Over, from) == 8, "Over.from: offset");
_Static_assert(offsetof(Over, length) == 16, "Over.length: offset");
_Static_assert(offsetof(Over, level) == 24, "Over.level: offset");
_Static_assert(offsetof(Over, n) == 28, "Over.n: offset");

typedef struct Spoken {
    double seconds;
    uint32_t phase;
    uint32_t zero;
} Spoken;
_Static_assert(sizeof(Spoken) == 16, "Spoken: size");
_Static_assert(_Alignof(Spoken) == 8, "Spoken: align");
_Static_assert(offsetof(Spoken, seconds) == 0, "Spoken.seconds: offset");
_Static_assert(offsetof(Spoken, phase) == 8, "Spoken.phase: offset");
_Static_assert(offsetof(Spoken, zero) == 12, "Spoken.zero: offset");

typedef struct Play {
    double at;
    uint32_t playing;
    uint32_t ready;
} Play;
_Static_assert(sizeof(Play) == 16, "Play: size");
_Static_assert(_Alignof(Play) == 8, "Play: align");
_Static_assert(offsetof(Play, at) == 0, "Play.at: offset");
_Static_assert(offsetof(Play, playing) == 8, "Play.playing: offset");
_Static_assert(offsetof(Play, ready) == 12, "Play.ready: offset");

typedef struct Export {
    uint32_t w;
    uint32_t h;
    uint32_t fps;
    uint32_t codec;
    float quality;
    uint32_t zero;
} Export;
_Static_assert(sizeof(Export) == 24, "Export: size");
_Static_assert(_Alignof(Export) == 4, "Export: align");
_Static_assert(offsetof(Export, w) == 0, "Export.w: offset");
_Static_assert(offsetof(Export, h) == 4, "Export.h: offset");
_Static_assert(offsetof(Export, fps) == 8, "Export.fps: offset");
_Static_assert(offsetof(Export, codec) == 12, "Export.codec: offset");
_Static_assert(offsetof(Export, quality) == 16, "Export.quality: offset");
_Static_assert(offsetof(Export, zero) == 20, "Export.zero: offset");

typedef struct Job {
    uint64_t bytes;
    uint32_t phase;
    float progress;
} Job;
_Static_assert(sizeof(Job) == 16, "Job: size");
_Static_assert(_Alignof(Job) == 8, "Job: align");
_Static_assert(offsetof(Job, bytes) == 0, "Job.bytes: offset");
_Static_assert(offsetof(Job, phase) == 8, "Job.phase: offset");
_Static_assert(offsetof(Job, progress) == 12, "Job.progress: offset");

typedef struct Join {
    double end;
    double at;
    double to;
    double cam_b;
    double cam;
    uint32_t cursors;
    uint32_t system_a;
    uint32_t mic_a;
    uint32_t system_b;
    uint32_t mic_b;
    uint32_t filmed_a;
    uint32_t filmed_b;
    uint32_t zero;
} Join;
_Static_assert(sizeof(Join) == 72, "Join: size");
_Static_assert(_Alignof(Join) == 8, "Join: align");
_Static_assert(offsetof(Join, end) == 0, "Join.end: offset");
_Static_assert(offsetof(Join, at) == 8, "Join.at: offset");
_Static_assert(offsetof(Join, to) == 16, "Join.to: offset");
_Static_assert(offsetof(Join, cam_b) == 24, "Join.cam_b: offset");
_Static_assert(offsetof(Join, cam) == 32, "Join.cam: offset");
_Static_assert(offsetof(Join, cursors) == 40, "Join.cursors: offset");
_Static_assert(offsetof(Join, system_a) == 44, "Join.system_a: offset");
_Static_assert(offsetof(Join, mic_a) == 48, "Join.mic_a: offset");
_Static_assert(offsetof(Join, system_b) == 52, "Join.system_b: offset");
_Static_assert(offsetof(Join, mic_b) == 56, "Join.mic_b: offset");
_Static_assert(offsetof(Join, filmed_a) == 60, "Join.filmed_a: offset");
_Static_assert(offsetof(Join, filmed_b) == 64, "Join.filmed_b: offset");
_Static_assert(offsetof(Join, zero) == 68, "Join.zero: offset");

typedef struct Adopted {
    double seconds;
    uint32_t phase;
    float progress;
    uint32_t w;
    uint32_t h;
    uint32_t sound;
    uint32_t zero;
} Adopted;
_Static_assert(sizeof(Adopted) == 32, "Adopted: size");
_Static_assert(_Alignof(Adopted) == 8, "Adopted: align");
_Static_assert(offsetof(Adopted, seconds) == 0, "Adopted.seconds: offset");
_Static_assert(offsetof(Adopted, phase) == 8, "Adopted.phase: offset");
_Static_assert(offsetof(Adopted, progress) == 12, "Adopted.progress: offset");
_Static_assert(offsetof(Adopted, w) == 16, "Adopted.w: offset");
_Static_assert(offsetof(Adopted, h) == 20, "Adopted.h: offset");
_Static_assert(offsetof(Adopted, sound) == 24, "Adopted.sound: offset");
_Static_assert(offsetof(Adopted, zero) == 28, "Adopted.zero: offset");

typedef struct Heard {
    uint32_t phase;
    float progress;
} Heard;
_Static_assert(sizeof(Heard) == 8, "Heard: size");
_Static_assert(_Alignof(Heard) == 4, "Heard: align");
_Static_assert(offsetof(Heard, phase) == 0, "Heard.phase: offset");
_Static_assert(offsetof(Heard, progress) == 4, "Heard.progress: offset");

typedef struct Found {
    uint32_t phase;
    float progress;
    uint32_t glances;
    uint32_t rows;
    uint32_t letters;
} Found;
_Static_assert(sizeof(Found) == 20, "Found: size");
_Static_assert(_Alignof(Found) == 4, "Found: align");
_Static_assert(offsetof(Found, phase) == 0, "Found.phase: offset");
_Static_assert(offsetof(Found, progress) == 4, "Found.progress: offset");
_Static_assert(offsetof(Found, glances) == 8, "Found.glances: offset");
_Static_assert(offsetof(Found, rows) == 12, "Found.rows: offset");
_Static_assert(offsetof(Found, letters) == 16, "Found.letters: offset");

typedef struct Glance {
    double a;
    double t;
    float top;
    float bottom;
    uint32_t first;
    uint32_t n;
} Glance;
_Static_assert(sizeof(Glance) == 32, "Glance: size");
_Static_assert(_Alignof(Glance) == 8, "Glance: align");
_Static_assert(offsetof(Glance, a) == 0, "Glance.a: offset");
_Static_assert(offsetof(Glance, t) == 8, "Glance.t: offset");
_Static_assert(offsetof(Glance, top) == 16, "Glance.top: offset");
_Static_assert(offsetof(Glance, bottom) == 20, "Glance.bottom: offset");
_Static_assert(offsetof(Glance, first) == 24, "Glance.first: offset");
_Static_assert(offsetof(Glance, n) == 28, "Glance.n: offset");

typedef struct Row {
    float x;
    float y;
    float w;
    float h;
    uint32_t from;
    uint32_t len;
} Row;
_Static_assert(sizeof(Row) == 24, "Row: size");
_Static_assert(_Alignof(Row) == 4, "Row: align");
_Static_assert(offsetof(Row, x) == 0, "Row.x: offset");
_Static_assert(offsetof(Row, y) == 4, "Row.y: offset");
_Static_assert(offsetof(Row, w) == 8, "Row.w: offset");
_Static_assert(offsetof(Row, h) == 12, "Row.h: offset");
_Static_assert(offsetof(Row, from) == 16, "Row.from: offset");
_Static_assert(offsetof(Row, len) == 20, "Row.len: offset");

#endif


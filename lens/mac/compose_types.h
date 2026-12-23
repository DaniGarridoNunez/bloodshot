// What compose.m tells compose.metal. Compiled as C and, pasted in front of the shader, as Metal.
#include <simd/simd.h>

// Where everything is at one instant. Lengths are output pixels at zoom 1.
typedef struct {
    simd_float2 center;    // The point at the middle of the view.
    float zoom;
    float back_zoom;
    simd_float2 back_center;
    simd_float2 tip;       // Pointer tip, on the unzoomed canvas.
    simd_float4 cam;       // Middle and half size.
    float cur_scale;
    float cam_radius;
    simd_float2 pane;      // What shows of the card: its middle from that of the card, and half its width.
} Pose;

// One decoded picture.
typedef struct {
    simd_float4x4 to_rgb;  // From stored to sRGB-encoded values in the file's own primaries.
    simd_float3x3 to_srgb; // From those primaries, in linear light.
    simd_float2 size;      // Texels.
    simd_float2 chroma;    // Where the first chroma sample sits, in luma texels.
    simd_float4 part;      // The texels that may be read: the first, and the one after the last. The first is even.
    unsigned planar;       // 1 for luma and chroma planes, 0 for RGB, 2 for linear sRGB with premultiplied alpha.
} Source;

// How the colours of the camera change, in linear light.
typedef struct {
    simd_float3 gain;      // Times each channel. Grey stays as light as it was.
    float lift;            // Light y goes to v / (v + (1 - y) ^ bend) with v = lift * y ^ bend: 0 and 1 stay
    float bend;            // where they are, and nothing between them is lost.
    float rich;            // Times how far a colour is from grey.
} Tone;

// What matte.m tells matte.metal.
typedef struct {
    Source camera;
    simd_float2 level;     // Times this plus that turns the luma of a mask film into a share.
    unsigned flag;         // `settle`: there is a mask before. `person`: the room is gone.
} Cut_out;

typedef struct {
    Pose was;              // Where the shutter opened.
    Pose now;
    simd_float2 size;      // Output pixels.
    simd_float4 card;      // Middle and half size.
    simd_float4 cam_uv;    // Part of the camera picture, already cropped to the bubble.
    simd_float4 cam_border_rgba;
    simd_float4 ring_rgba; // Alpha already faded.
    simd_float2 ring;      // Middle.
    simd_float4 cursor;    // From tip to top left, then size, at cur_scale 1.
    simd_float2 cursor_texels;
    Source screen;
    Source camera;
    Tone tone;
    float radius;
    float bezel;           // Width of the dark edge around the card. 0 for none.
    float shadow;
    float ring_radius;
    float ring_width;
    float cur_alpha;
    float cam_alpha;
    float cam_border;
    float cam_shadow;
    float cam_squircle;
    unsigned toned;        // 0 leaves the camera's colours alone.
    float levels;          // Steps to dither to. 0 for none.
    float dark;            // How much is dimmed outside of the lit boxes.
    unsigned hidden;       // How many boxes hide what is under them. They come first,
    unsigned lit;          // and then as many that are lit up.
    unsigned loupes;
} Shot;

// A part of the picture that is hidden or lit, on the unzoomed canvas, from the middle of the card.
typedef struct {
    simd_float4 at;        // Middle and half size.
    float radius;
    float alpha;
} Box;

// The canvas once more, enlarged inside a box. Two moments, as in `Shot`.
typedef struct {
    simd_float4 was_at;    // Middle and half size of the box, in output pixels.
    simd_float4 now_at;
    simd_float2 was_center; // As in `Pose`.
    simd_float2 now_center;
    float was_zoom;
    float now_zoom;
    float radius;
    float rim;             // How much there is of its rim and its shadow, 0..1.
} Loupe;

// Control points along each side of the smooth patch of colour that lies over a hidden box.
enum { WEAVE = 4 };

// What `weave` needs to know about the picture.
typedef struct {
    Source screen;
    simd_float2 card;      // Half its size.
    unsigned hidden;
} Loom;

// Two words of a caption, counted from 1, and how much each is lit, 0..1.
typedef struct {
    unsigned word[2];
    float much[2];
} Glow;

// Two laid out texts, one changing into the other.
typedef struct {
    simd_int2 at[2];       // Top left, in output pixels.
    Glow glow[2];
    simd_float4 light;     // What a word that is said has over the others, sRGB.
    float later;           // Share of the second one.
    float alpha;
} Sheet;

// Words or an arrow on the picture. Places are on the unzoomed canvas, in output pixels.
typedef struct {
    simd_float2 size;      // Of the canvas.
    simd_float2 was_center; // As in `Pose`.
    simd_float2 now_center;
    float was_zoom;
    float now_zoom;
    simd_float4 at;        // Middle and half size of all of it with its shadow.
    simd_float2 curve[3];  // The line of an arrow: its ends, and in the middle what it bends to.
    simd_float2 barbs[2];  // From its end to here go the two strokes of its head.
    simd_float4 ink;
    simd_float4 rim;
    float tail;            // Half its width at the start,
    float tip;             // and at the end and in the head.
    float edge;            // Width of the rim around it.
    float alpha;
} Mark;

// A backdrop of five colours.
typedef struct {
    simd_float4 rgb[5];
    float aspect;
    float seed;
} Mesh;

typedef struct {
    simd_float2 step;      // From one tap to the next, along one axis.
    float sigma;           // Taps.
    float lod;
} Blur;

// RGB to luma and chroma planes.
typedef struct {
    simd_float4 y;
    simd_float4 cb;
    simd_float4 cr;
    float scale;           // From code values to what the texture stores.
    unsigned rows;         // Luma rows for each chroma row.
} Planes;

typedef struct {
    simd_float4 rgb[256];  // OKLab.
    unsigned count;
} Palette;

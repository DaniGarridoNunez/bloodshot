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
} Pose;

// One decoded picture.
typedef struct {
    simd_float4x4 to_rgb;  // From stored to sRGB-encoded values in the file's own primaries.
    simd_float3x3 to_srgb; // From those primaries, in linear light.
    simd_float2 size;      // Texels.
    simd_float2 chroma;    // Where the first chroma sample sits, in luma texels.
    unsigned planar;       // 1 for luma and chroma planes, 0 for RGB, 2 for linear sRGB with premultiplied alpha.
} Source;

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
    float radius;
    float shadow;
    float ring_radius;
    float ring_width;
    float cur_alpha;
    float cam_alpha;
    float cam_border;
    float cam_shadow;
    float cam_squircle;
    float levels;          // Steps to dither to. 0 for none.
} Shot;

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

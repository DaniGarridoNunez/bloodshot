// The stand-in for a camera: a drawn person in a room.
#pragma once
#import <CoreVideo/CoreVideo.h>

// BLOODSHOT_FAKE.
extern bool fake_devices;

// Picture `frame` of the stand-in, into a 420v buffer of 1920 by 1080. Blocks for about a millisecond.
// Sixteen lights on the clock behind the person show the last 16 bits of `frame`.
enum { PERSON_FPS = 30 };
void draw_person(CVPixelBufferRef into, int64_t frame);

// Where the person is in a picture that `draw_person` made, read off its clock: `w` by `h` bytes, 255 for
// all person. The edge takes `soft` pixels of the camera to fade and is up to `astray` of them off its place,
// each time another way. False for any other picture.
bool outline_person(CVPixelBufferRef picture, uint8_t *out, uint32_t w, uint32_t h, float soft, float astray);

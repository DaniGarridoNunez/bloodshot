// What the files of the capture half share. Times are seconds of the host clock.
#pragma once
#define Style MacStyle // MacTypes.h has a `Style` of its own
#import <AVFoundation/AVFoundation.h>
#import <AppKit/AppKit.h>
#import <CoreMedia/CoreMedia.h>
#undef Style
#include "lens.h"

enum { SCREEN, CAMERA, MIC };
enum { UNKNOWN, DENIED, GRANTED };
enum { DISPLAY, WINDOW, AREA };
enum { IDLE, STARTING, ROLLING, PAUSED, FINISHING, DONE, FAILED };
enum { MOVE, DOWN, UP, SCROLL, KEY, MARK };

#define RATE 48000

// VIAL_FAKE, VIAL_POINTER and VIAL_SCREEN.
extern bool fake_devices;
extern NSString *pointer_script, *screen_movie;

double host_now(void);
void listen_for_files(void);
static inline NSString *text(Bytes s, size_t n) {
    return [[NSString alloc] initWithBytes:s length:n encoding:NSUTF8StringEncoding];
}
void put_text(uint8_t *out, size_t cap, NSString *s);

// Any queue. The recording takes what it can use.
void rec_camera(CVPixelBufferRef picture, double at);
void rec_mic(const float *samples, size_t n, double at);
bool mic_is_open(void);

// Picture `frame` of the stand-in for a camera, into a 420v buffer of 1920 by 1080. Blocks for about a
// millisecond. Sixteen lights on the clock behind the person show the last 16 bits of `frame`.
enum { PERSON_FPS = 30 };
void draw_person(CVPixelBufferRef into, int64_t frame);

// The movie `screen_movie`, playing in place of the main display. `show` gets each picture and its host time.
@interface StandIn : NSObject
+ (double)scale; // pixels per point
+ (CGRect)window; // a part of it that is listed as a window
- (instancetype)initWithPart:(CGRect)pixels show:(void (^)(CVPixelBufferRef, double))show;
- (void)startOn:(dispatch_queue_t)queue;
- (void)stop;
@end

// Something the pointer or keyboard did, before it is placed in the picture.
typedef struct {
    double at;
    CGPoint where; // global points from the top left of the main display
    uint32_t kind, arg;
} Poke;

// What is kept of a key press, as `reel.Event.arg` has it: 0 for whatever could be writing.
uint32_t kept_of_key(NSEvent *e);

// Where the pointer is and what it does: the real one, or a script. Belongs to one queue.
@interface Pointer : NSObject
- (instancetype)initWithFolder:(NSURL *)folder queue:(dispatch_queue_t)queue poke:(void (^)(Poke))poke;
// `first` is when the first recorded frame was shown.
- (void)startAt:(double)first;
- (CGPoint)whereAt:(double)now;
// Index of the pointer's picture now. Saves the picture when it is new.
- (uint32_t)shape;
- (uint32_t)shapeOf:(NSCursor *)cursor;
// Stops listening and calls `done` on the queue once every file is on disk.
- (void)stop:(void (^)(void))done;
@property(readonly) NSArray<NSURL *> *files;
@end

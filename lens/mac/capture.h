// What the files of the capture half share. Times are seconds of the host clock.
#pragma once
#define Style MacStyle // MacTypes.h has a `Style` of its own
#import <AVFoundation/AVFoundation.h>
#import <AppKit/AppKit.h>
#import <CoreMedia/CoreMedia.h>
#undef Style
#include "lens.h"
#import "person.h"

enum { SCREEN, CAMERA, MIC };
enum { UNKNOWN, DENIED, GRANTED };
enum { CLOSED, OPENING, LIVE, MUTE, DEAD };
enum { DISPLAY, WINDOW, AREA, PHONE };
enum { IDLE, STARTING, ROLLING, PAUSED, FINISHING, DONE, FAILED };
enum { MOVE, DOWN, UP, SCROLL, KEY, MARK };

#define RATE 48000

// BLOODSHOT_FAKE, BLOODSHOT_POINTER, BLOODSHOT_SCREEN, BLOODSHOT_CAMERA and BLOODSHOT_PHONE.
void set_fakes(NSString *words);
bool fake(NSString *word);
// True from A to B seconds after the words were set, with `word=A-B` among them.
bool fake_during(NSString *word);
extern NSString *pointer_script, *screen_movie, *camera_movie, *phone_movie;

double host_now(void);
void listen_for_files(void);
static inline NSString *text(Bytes s, size_t n) {
    return [[NSString alloc] initWithBytes:s length:n encoding:NSUTF8StringEncoding];
}
void put_text(uint8_t *out, size_t cap, NSString *s);

// Any queue. The recording takes what it can use.
void rec_camera(CVPixelBufferRef picture, double at);
void rec_mic(const float *samples, size_t n, double at);
// The same for somebody who speaks over a video.
void speak_mic(const float *samples, size_t n, double at);
uint32_t camera_state(void);
uint32_t mic_state(void);
// A device that has been open for so long without a sign of life has failed. An iPhone takes seconds.
#define PATIENCE 8.0
// And so has one that went quiet for so long after it worked.
#define STALLED 2.0

// The movie `screen_movie`, playing in place of the main display, or another one. `show` gets each picture and its host time.
@interface StandIn : NSObject
+ (double)scale; // pixels per point
+ (CGRect)window; // a part of it that is listed as a window
// `pixels` is the part to show, CGRectNull for all of it.
- (instancetype)initWithMovie:(NSString *)path part:(CGRect)pixels show:(void (^)(CVPixelBufferRef, double))show;
@property OSType format; // of its pictures, 420f unless it is set before the start
- (void)startOn:(dispatch_queue_t)queue;
- (void)stop;
@end

// Has macOS list iPhones and iPads on the cable from now on, each some seconds after it was attached.
// Blocks for up to 90 ms and keeps a helper of the system's running, with 10 MB. Nothing is captured.
void allow_phones(void);
void each_phone(void (^use)(uint64_t id, NSString *name));

// An iPhone or iPad on the cable. Its first picture that is not black sets the size of all of them:
// after the device is turned they are fitted into it. The blocks run on `queue`, `gone` when nothing more will come.
@interface Phone : NSObject <AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate>
- (instancetype)initWithId:(uint64_t)id queue:(dispatch_queue_t)queue show:(void (^)(CVPixelBufferRef, double))show
                      hear:(void (^)(const float *const *, size_t, double))hear gone:(void (^)(NSString *why))gone;
- (void)stop;
@end

// The two channels of a buffer of 32 bit floats that are not interleaved.
void with_planes(CMSampleBufferRef b, void (^use)(const float *const *planes, size_t n));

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

// What speaking over a video needs of the half that plays it. Main thread.

// The folder of the open take, or nil.
NSString *over_folder(void);
// The file of voice-over `n` will be another one.
void forget_over(uint32_t n);
// How much sound there is in a file, 0 when it cannot be read. Takes a while, on any thread.
double sound_seconds(NSURL *file);
// Plays output seconds `at` to `end` without a sound. Returns the host second at which `at` is seen.
double play_unheard(double at, double end);

// A movie file while it is being written. Everything here belongs to the recording's queue.
// Times are seconds from the start of the file.
#pragma once
#include "capture.h"

// Seconds of sound that wait at most for an encoder or a disk that is busy.
enum { HOLDS = 10 };

// One AAC track. The writer puts sound end to end and ignores its timestamps, so this places every
// sample itself: gaps become silence, and sound that is out of step is stretched back into it.
// What the writer has no room for yet waits, and `put` and `drain` go on with it.
@interface Sound : NSObject
- (instancetype)initWithChannels:(int)n;
- (void)put:(const float *const *)planes count:(size_t)n at:(double)t;
// Fills what is missing up to sample `end` with silence.
- (void)silenceTo:(int64_t)end;
// Whether nothing waits any more.
- (bool)drain;
@property(readonly) AVAssetWriterInput *input;
@property(readonly) double waits; // Seconds that do.
@property(readonly) double taken; // Those before, which the writer has.
@end

@interface Movie : NSObject
// `screen` sets the quality, and the colour tags of the desktop. A camera's frames bring their own.
- (instancetype)initWithFile:(NSURL *)file width:(int)w height:(int)h fps:(uint32_t)fps screen:(bool)screen sound:(NSArray<Sound *> *)sound;
// False when the encoder is behind and the picture was dropped, or the file cannot be written.
- (bool)put:(CVPixelBufferRef)picture at:(double)t;
// Fills every sound track with silence up to `t`, where it has nothing yet.
- (void)silenceTo:(double)t;
// Shows the last picture until `end`, fills the sound up to it and closes the file.
- (void)finishAt:(double)end then:(void (^)(void))done;
- (void)cancel;
@property(readonly) NSURL *file;
@property(readonly) NSError *error;
@property(readonly) double last; // time of the last picture, negative before the first
@property(readonly) uint32_t dropped;
@end

// Films that are written from what other films hold, in the background. `join.m` makes one recording of two that
// way, `adopt.m` a recording of a movie.
#pragma once
#import "compose.h"
#import <CoreImage/CoreImage.h>

enum { RATE = 48000, SCALE = 60000 };

NSError *because(NSString *why);
// 1 or 2. More are put together into two.
int channels_of(AVAssetTrack *sound);

// The pictures of one film, one after the other.
@interface Pictures : NSObject {
@public
    double weight;             // What a second of it costs, next to a second that is copied.
    CIContext *screen;         // Set for a film in HDR, to press it into what a screen shows.
}
// They get `shift` seconds later. A screen shows its first one from `from` on, however late it is, because until
// then the last one of the film before would show, which nobody hides any more. A camera that begins later than
// that stays away until then: nobody was asked to hide it there. `like` is the film that they have to fit into.
- (instancetype)initWithTrack:(AVAssetTrack *)track camera:(bool)camera shift:(double)shift from:(double)from like:(CMVideoFormatDescriptionRef)like quality:(float)quality;
// What `output`, which gives pictures and not samples, makes of a film. They are encoded as `like` says.
- (instancetype)initWithReader:(AVAssetReader *)reader output:(AVAssetReaderOutput *)output like:(CMVideoFormatDescriptionRef)like quality:(float)quality;
// NULL after the last, and when `failed` says why there is no other.
- (CMSampleBufferRef)next;
@property(readonly) bool failed;
@end

// One sound track of up to two films.
@interface Voices : NSObject {
@public
    int channels;
    int64_t next, end;         // Samples so far, and in all.
    Tap *tap[2];               // Nil where a film had none.
    int64_t at[2], to[2];      // Where each lies.
}
@end

@interface Splice : NSObject {
@public
    NSString *first, *second;  // What it is made of. The same when that is one.
    NSMutableArray<AVAsset *> *read; // Their films. Tracks do not keep them alive.
    _Atomic uint32_t phase;
    _Atomic double done, whole; // Seconds of film, dear ones counted more.
    _Atomic bool stop;
}
- (NSError *)write:(NSString *)path pictures:(NSArray<Pictures *> *)pictures sound:(NSArray<Voices *> *)sound until:(double)end;
@end

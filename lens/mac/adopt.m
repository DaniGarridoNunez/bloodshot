// Makes a recording of a movie that somebody had already. The movie is only read. Its pictures are copied when
// everything else in Bloodshot can work with them as they are, and are otherwise encoded again as the recorder writes them.
#import "join.h"
#import <VideoToolbox/VideoToolbox.h>

// The longest way from a key frame to a picture that a jump may take, in pixels to decode.
static const double FAR = 600e6;
// The longest side that is kept. Hardware encodes no more than 8192.
static const double MOST = 7680;

@interface Adopting : Splice {
@public
    NSString *near;
    NSString *room;            // A folder of its own, which the system empties after a crash.
    Adopted made;
}
@end

@implementation Adopting

- (NSString *)into { return [room stringByAppendingPathComponent:@"movie.bloodshot"]; }
- (NSError *)no:(NSString *)why {
    NSString *name = first.lastPathComponent;
    // The sentence has to fit into the bar.
    if (name.length > 36) name = [NSString stringWithFormat:@"%@…%@", [name substringWithRange:[name rangeOfComposedCharacterSequencesForRange:NSMakeRange(0, 24)]],
                                  [name substringWithRange:[name rangeOfComposedCharacterSequencesForRange:NSMakeRange(name.length - 10, 10)]]];
    return because([NSString stringWithFormat:why, name]);
}

// All that is heard, at its time. A call that was recorded has holes in its sound, and the packet before a hole lasts
// longer than what is in it. macOS plays on at once there, and from then on everything too early.
// Nil when a part of it cannot be laid there.
static AVAsset *on_time(NSArray<AVAssetTrack *> *audible) {
    AVMutableComposition *all = [AVMutableComposition composition];
    __block bool torn = false;
    for (AVAssetTrack *track in audible) {
        AVMutableCompositionTrack *t = [all addMutableTrackWithMediaType:AVMediaTypeAudio preferredTrackID:kCMPersistentTrackID_Invalid];
        void (^lay)(CMTime, CMTime) = ^(CMTime from, CMTime to) {
            if (CMTimeCompare(from, to) < 0 && ![t insertTimeRange:CMTimeRangeFromTimeToTime(from, to) ofTrack:track atTime:from error:NULL]) torn = true;
        };
        const AudioStreamBasicDescription *d = CMAudioFormatDescriptionGetStreamBasicDescription((__bridge CMAudioFormatDescriptionRef)track.formatDescriptions.firstObject);
        CMTime half = CMTimeMake(d ? d->mFramesPerPacket / 2 : 0, d ? d->mSampleRate : 1);
        for (AVAssetTrackSegment *s in track.segments) {
            if (s.empty) continue;
            CMTimeRange source = s.timeMapping.source, target = s.timeMapping.target;
            CMTime from = target.start;
            AVSampleCursor *packet = half.value ? [track makeSampleCursorWithPresentationTimeStamp:source.start] : nil;
            for (bool more = packet != nil; more && CMTimeCompare(packet.presentationTimeStamp, CMTimeRangeGetEnd(source)) < 0; more = [packet stepInDecodeOrderByCount:1] == 1) {
                CMTime lasts = packet.currentSampleDuration;
                if (CMTimeCompare(lasts, CMTimeMultiply(half, 5)) < 0) continue;
                // A piece that touches the long packet, or has to start its decoder on it, plays one packet late.
                CMTime at = CMTimeMapTimeFromRangeToRange(packet.presentationTimeStamp, source, target);
                lay(from, CMTimeSubtract(at, half));
                from = CMTimeAdd(CMTimeAdd(at, lasts), CMTimeMultiply(half, 3));
            }
            lay(from, CMTimeRangeGetEnd(target));
        }
    }
    return torn ? nil : all;
}

// 8 bits a channel, with half the colour each way.
static bool plain(CMVideoFormatDescriptionRef format) {
    CFDictionaryRef atoms = CMFormatDescriptionGetExtension(format, kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms);
    FourCharCode codec = CMFormatDescriptionGetMediaSubType(format);
    if (codec != 'avc1' && codec != 'hvc1') return false;
    id atom = ((__bridge NSDictionary *)atoms)[codec == 'avc1' ? @"avcC" : @"hvcC"];
    NSData *head = [atom isKindOfClass:NSArray.class] ? [atom firstObject] : atom;
    const uint8_t *b = head.bytes;
    if (head.length < 2) return false;
    return codec == 'avc1' ? b[1] == 66 || b[1] == 77 || b[1] == 88 || b[1] == 100 : (b[1] & 31) == 1;
}

static bool tagged(CMVideoFormatDescriptionRef format, CFStringRef key, CFStringRef value) {
    CFTypeRef tag = CMFormatDescriptionGetExtension(format, key);
    return tag && CFEqual(tag, value);
}
static bool bright(CMVideoFormatDescriptionRef f) {
    return tagged(f, kCMFormatDescriptionExtension_TransferFunction, kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG) ||
           tagged(f, kCMFormatDescriptionExtension_TransferFunction, kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ);
}

// Whether the editor can jump, play and export with these pictures as well as with its own.
static bool fits(AVAssetTrack *track, Film *film) {
    CMVideoFormatDescriptionRef format = (__bridge CMVideoFormatDescriptionRef)track.formatDescriptions.firstObject;
    if (track.formatDescriptions.count != 1 || !plain(format) || bright(format)) return false;
    if (!CGAffineTransformIsIdentity(track.preferredTransform) || !CGSizeEqualToSize(track.naturalSize, CGSizeMake(film->size.x, film->size.y))) return false;
    if (fmax(film->size.x, film->size.y) > MOST || track.nominalFrameRate > 61) return false;
    // More than one piece, or one that is not as fast as it was filmed.
    NSUInteger pieces = 0;
    for (AVAssetTrackSegment *s in track.segments) {
        if (s.empty) continue;
        if (pieces++ || fabs(CMTimeGetSeconds(s.timeMapping.source.duration) - CMTimeGetSeconds(s.timeMapping.target.duration)) > 0.001) return false;
    }
    uint32_t most = 0;
    for (uint32_t i = 0; i < film->count; i++) {
        // Something from before the beginning, which was cut off and is there only to be leaned on.
        if (film->samples[i].pts < -0.0005) return false;
        most = MAX(most, i - film->samples[i].key + 1);
    }
    return most * (double)film->size.x * film->size.y <= FAR;
}

// Every picture upright, in square pixels and in the colours of a screen.
- (Pictures *)redrawn:(AVAssetTrack *)track until:(CMTime)end {
    CMVideoFormatDescriptionRef format = (__bridge CMVideoFormatDescriptionRef)track.formatDescriptions.firstObject;
    CGRect shown = CGRectApplyAffineTransform((CGRect) { .size = track.naturalSize }, track.preferredTransform);
    double k = fmin(1, MOST / fmax(shown.size.width, shown.size.height));
    int w = (int)(shown.size.width * k) & ~1, h = (int)(shown.size.height * k) & ~1;
    if (w < 2 || h < 2) return nil;

    AVMutableVideoCompositionLayerInstruction *layer = [AVMutableVideoCompositionLayerInstruction videoCompositionLayerInstructionWithAssetTrack:track];
    [layer setTransform:CGAffineTransformConcat(CGAffineTransformConcat(track.preferredTransform, CGAffineTransformMakeTranslation(-shown.origin.x, -shown.origin.y)), CGAffineTransformMakeScale(k, k)) atTime:kCMTimeZero];
    AVMutableVideoCompositionInstruction *all = [AVMutableVideoCompositionInstruction videoCompositionInstruction];
    all.timeRange = CMTimeRangeMake(kCMTimeZero, end);
    all.layerInstructions = @[ layer ];
    AVMutableVideoComposition *how = [AVMutableVideoComposition videoComposition];
    how.instructions = @[ all ];
    how.renderSize = CGSizeMake(w, h);
    how.frameDuration = CMTimeMake(1, 60);
    // As the film has them, unless those are more than a screen shows.
    if (track.nominalFrameRate <= 61) how.sourceTrackIDForFrameTiming = track.trackID;
    bool screen = tagged(format, kCMFormatDescriptionExtension_TransferFunction, kCMFormatDescriptionTransferFunction_sRGB);
    // The system's own way from HDR to a screen makes white a grey, so `Pictures` does that part.
    bool hdr = bright(format);
    how.colorPrimaries = hdr ? AVVideoColorPrimaries_ITU_R_2020 : AVVideoColorPrimaries_ITU_R_709_2;
    how.colorTransferFunction = hdr ? (__bridge NSString *)CMFormatDescriptionGetExtension(format, kCMFormatDescriptionExtension_TransferFunction) : screen ? AVVideoTransferFunction_IEC_sRGB : AVVideoTransferFunction_ITU_R_709_2;
    how.colorYCbCrMatrix = hdr ? AVVideoYCbCrMatrix_ITU_R_2020 : AVVideoYCbCrMatrix_ITU_R_709_2;

    AVAssetReaderVideoCompositionOutput *output = [AVAssetReaderVideoCompositionOutput assetReaderVideoCompositionOutputWithVideoTracks:@[ track ] videoSettings:@{
        (id)kCVPixelBufferPixelFormatTypeKey: @(hdr ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange), (id)kCVPixelBufferIOSurfacePropertiesKey: @{} }];
    output.videoComposition = how;
    CMVideoFormatDescriptionRef like;
    CMVideoFormatDescriptionCreate(NULL, kCMVideoCodecType_HEVC, w, h, (__bridge CFDictionaryRef)@{
        (id)kCMFormatDescriptionExtension_ColorPrimaries: (id)kCMFormatDescriptionColorPrimaries_ITU_R_709_2,
        (id)kCMFormatDescriptionExtension_TransferFunction: (id)(screen ? kCMFormatDescriptionTransferFunction_sRGB : kCMFormatDescriptionTransferFunction_ITU_R_709_2),
        (id)kCMFormatDescriptionExtension_YCbCrMatrix: (id)kCMFormatDescriptionYCbCrMatrix_ITU_R_709_2 }, &like);
    Pictures *p = [[Pictures alloc] initWithReader:[AVAssetReader assetReaderWithAsset:track.asset error:NULL] output:output like:like quality:0.85];
    CFRelease(like);
    if (hdr) p->screen = [CIContext contextWithOptions:@{ kCIContextCacheIntermediates: @NO }];
    made.w = w, made.h = h;
    return p;
}

- (NSError *)work {
    AVURLAsset *movie = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:first] options:@{ AVURLAssetPreferPreciseDurationAndTimingKey: @YES }];
    read = [@[ movie ] mutableCopy];
    dispatch_semaphore_t known = dispatch_semaphore_create(0);
    [movie loadValuesAsynchronouslyForKeys:@[ @"tracks", @"duration", @"hasProtectedContent" ] completionHandler:^{ dispatch_semaphore_signal(known); }];
    dispatch_semaphore_wait(known, DISPATCH_TIME_FOREVER);
    NSString *const damaged = @"“%@” is damaged, or no movie that macOS can play.";
    if ([movie statusOfValueForKey:@"tracks" error:NULL] != AVKeyValueStatusLoaded) return [self no:damaged];
    if (movie.hasProtectedContent) return [self no:@"“%@” is protected against copying, so Bloodshot can't open it."];
    NSArray<AVAssetTrack *> *filmed = [movie tracksWithMediaType:AVMediaTypeVideo], *all = [movie tracksWithMediaType:AVMediaTypeAudio];
    NSPredicate *on = [NSPredicate predicateWithBlock:^BOOL(AVAssetTrack *t, NSDictionary *b) { return t.enabled; }];
    AVAssetTrack *track = [filmed filteredArrayUsingPredicate:on].firstObject ?: filmed.firstObject;
    if (!track) return [self no:all.count ? @"There is no picture in “%@”, only sound." : damaged];
    if (!track.decodable) return [self no:@"The picture in “%@” is of a kind that macOS can't play."];
    CMTime end = movie.duration;
    double seconds = CMTimeGetSeconds(end);
    Film *film = [[Film alloc] initWithAsset:movie];
    NSDictionary *file = [NSFileManager.defaultManager attributesOfItemAtPath:first error:NULL];
    if (!film || !(seconds > 0)) return [self no:damaged];
    for (uint32_t i = 0; i < film->count; i++)
        if (film->samples[i].offset + film->samples[i].size > (int64_t)file.fileSize) return [self no:@"“%@” is damaged. The end of it is missing."];

    bool copied = fits(track, film);
    NSError *error;
    // On the disk that it will stay on.
    room = [NSFileManager.defaultManager URLForDirectory:NSItemReplacementDirectory inDomain:NSUserDomainMask appropriateForURL:[NSURL fileURLWithPath:near] create:YES error:&error].path;
    if (!room || ![NSFileManager.defaultManager createDirectoryAtPath:self.into withIntermediateDirectories:NO attributes:nil error:&error]) return error;

    Pictures *pictures;
    if (copied) {
        made.w = film->size.x, made.h = film->size.y;
        pictures = [[Pictures alloc] initWithTrack:track camera:false shift:0 from:0 like:(__bridge CMVideoFormatDescriptionRef)track.formatDescriptions.firstObject quality:1];
    } else pictures = [self redrawn:track until:end];
    if (!pictures) return [self no:damaged];
    NSArray<AVAssetTrack *> *audible = [all filteredArrayUsingPredicate:on];
    NSMutableArray<Voices *> *sound = [NSMutableArray array];
    if (audible.count) {
        Voices *v = [Voices new];
        v->channels = audible.count == 1 ? channels_of(audible[0]) : 2;
        v->end = v->to[0] = llround(seconds * RATE);
        AVAsset *heard = on_time(audible);
        if (!heard) return [self no:@"The sound in “%@” can't be read."];
        v->tap[0] = [[Tap alloc] initWithSound:heard channels:v->channels];
        [sound addObject:v];
    }
    made.sound = audible.count > 0;
    made.seconds = seconds;
    whole = pictures->weight * seconds;
    return [self write:[self.into stringByAppendingPathComponent:@"screen.mov"] pictures:@[ pictures ] sound:sound until:seconds];
}

- (void)clear { if (room) [NSFileManager.defaultManager removeItemAtPath:room error:NULL]; }

@end

static Adopting *adopting;

void lens_adopt(Bytes path, size_t n, Bytes near, size_t m) {
    lens_adopt_stop();
    Adopting *a = adopting = [Adopting new];
    a->first = a->second = text(path, n), a->near = text(near, m);
    a->phase = WORKING;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *error = [a work];
        if (error || a->stop) [a clear];
        if (error && !a->stop) lens_fail((error.code == AVErrorDiskFull ? @"The disk is full." : error.localizedDescription).UTF8String);
        a->phase = error || a->stop ? FAILED : DONE;
        // Stopped at the last moment, after it was looked at.
        if (a->stop) [a clear];
    });
}

void lens_adopt_stop(void) {
    if (!adopting) return;
    adopting->stop = true;
    if (adopting->phase == DONE) [adopting clear];
    adopting = nil;
}

void lens_adopted(Adopted *out) {
    *out = (Adopted) {};
    if (!adopting) return;
    uint32_t phase = adopting->phase;
    if (phase == DONE) *out = adopting->made;
    out->phase = phase;
    out->progress = phase == DONE ? 1 : fmin(adopting->done / fmax(adopting->whole, 1), 1);
}

size_t lens_adopt_dir(uint8_t *out, size_t cap) {
    if (!adopting || adopting->phase != DONE) return 0;
    NSData *path = [adopting.into dataUsingEncoding:NSUTF8StringEncoding];
    if (path.length > cap) return 0;
    memcpy(out, path.bytes, path.length);
    return path.length;
}

// Makes one recording of two. The films of the second go behind those of the first, in a folder of their own
// on the same disk, and neither of the two is touched. Pictures are copied as they are. Only those of another
// size are encoded again.
#import "join.h"
#include <fcntl.h>
#include <stdio.h>
#include <sys/mount.h>
#include <unistd.h>

// The files that are made anew here, by whoever calls, or once somebody wants them, or that are only about the first
// alone. The rest belongs to the first recording's edit and goes along.
static NSString *const anew[] = { @"screen.mov", @"camera.mov", @"cursors.txt", @"events.bin", @"events.part", @"take.json", @"edit.json", @"draft.json", @"words.json", @"voice.m4a", @"mask.mov", @"faces.bin", @"agent.json", @"QuickLook" };

NSError *because(NSString *why) { return [NSError errorWithDomain:@"bloodshot" code:1 userInfo:@{ NSLocalizedDescriptionKey: why }]; }
static NSString *called(NSString *folder) { return folder.lastPathComponent.stringByDeletingPathExtension; }
static NSError *torn(NSString *folder) { return because([NSString stringWithFormat:@"“%@” can't be read to its end.", called(folder)]); }
static NSError *missing(NSString *what, NSString *folder) { return because([NSString stringWithFormat:@"%@ is missing from “%@”, so the two can't become one.", what, called(folder)]); }

@implementation Pictures {
    AVAssetReader *reader;
    AVAssetReaderOutput *output;
    double shift, from;
    bool camera, begun, over;
    _Atomic bool broken;       // The encoder says so on a thread of its own.
    // For pictures of another size.
    VTCompressionSessionRef encoder;
    VTPixelTransferSessionRef fit;
    NSMutableArray *encoded;   // `CMSampleBufferRef`
}

- (instancetype)initWithTrack:(AVAssetTrack *)track camera:(bool)face shift:(double)by from:(double)start like:(CMVideoFormatDescriptionRef)like quality:(float)quality {
    self = [super init];
    camera = face, shift = by, from = start, weight = 1;
    CMVideoFormatDescriptionRef own = (__bridge CMVideoFormatDescriptionRef)track.formatDescriptions.firstObject;
    CMVideoDimensions size = CMVideoFormatDescriptionGetDimensions(like), was = CMVideoFormatDescriptionGetDimensions(own);
    bool same = size.width == was.width && size.height == was.height && CMFormatDescriptionGetMediaSubType(own) == CMFormatDescriptionGetMediaSubType(like);
    reader = [AVAssetReader assetReaderWithAsset:track.asset error:NULL];
    output = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:track outputSettings:same ? nil : @{
        (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange), (id)kCVPixelBufferIOSurfacePropertiesKey: @{} }];
    output.alwaysCopiesSampleData = NO;
    [reader addOutput:output];
    broken = !reader || ![reader startReading];
    if (!same) [self encodeLike:like quality:quality];
    return self;
}

- (instancetype)initWithReader:(AVAssetReader *)r output:(AVAssetReaderOutput *)o like:(CMVideoFormatDescriptionRef)like quality:(float)quality {
    self = [super init];
    reader = r, output = o;
    output.alwaysCopiesSampleData = NO;
    [reader addOutput:output];
    broken = !reader || ![reader startReading];
    [self encodeLike:like quality:quality];
    return self;
}

- (void)encodeLike:(CMVideoFormatDescriptionRef)like quality:(float)quality {
    CMVideoDimensions size = CMVideoFormatDescriptionGetDimensions(like);
    weight = 20;
    encoded = [NSMutableArray array];
    VTPixelTransferSessionCreate(NULL, &fit);
    VTSessionSetProperty(fit, kVTPixelTransferPropertyKey_ScalingMode, kVTScalingMode_Letterbox);
    broken = broken || VTCompressionSessionCreate(NULL, size.width, size.height, kCMVideoCodecType_HEVC, NULL,
        (__bridge CFDictionaryRef)@{ (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange), (id)kCVPixelBufferIOSurfacePropertiesKey: @{} },
        NULL, NULL, NULL, &encoder) != noErr;
    if (broken) return;
    // As the recorder writes them. See movie.m.
    NSMutableDictionary *how = [@{
        (id)kVTCompressionPropertyKey_ProfileLevel: (id)kVTProfileLevel_HEVC_Main_AutoLevel,
        (id)kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality: @YES,
        (id)kVTCompressionPropertyKey_Quality: @(quality),
        (id)kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration: @1,
        (id)kVTCompressionPropertyKey_AllowFrameReordering: @NO,
    } mutableCopy];
    CFStringRef tags[][3] = {
        { kCMFormatDescriptionExtension_ColorPrimaries, kVTCompressionPropertyKey_ColorPrimaries, kVTPixelTransferPropertyKey_DestinationColorPrimaries },
        { kCMFormatDescriptionExtension_TransferFunction, kVTCompressionPropertyKey_TransferFunction, kVTPixelTransferPropertyKey_DestinationTransferFunction },
        { kCMFormatDescriptionExtension_YCbCrMatrix, kVTCompressionPropertyKey_YCbCrMatrix, kVTPixelTransferPropertyKey_DestinationYCbCrMatrix },
    };
    for (int i = 0; i < 3; i++) {
        CFTypeRef tag = CMFormatDescriptionGetExtension(like, tags[i][0]);
        if (!tag) continue;
        how[(__bridge id)tags[i][1]] = (__bridge id)tag;
        VTSessionSetProperty(fit, tags[i][2], tag);
    }
    VTSessionSetProperties(encoder, (__bridge CFDictionaryRef)how);
}

- (void)dealloc {
    if (encoder) VTCompressionSessionInvalidate(encoder), CFRelease(encoder);
    if (fit) VTPixelTransferSessionInvalidate(fit), CFRelease(fit);
}

- (bool)failed { return broken || reader.status == AVAssetReaderStatusFailed; }

- (CMTime)place:(CMTime)t {
    double at = CMTimeGetSeconds(t) + shift;
    if (!begun && (!camera || at - from < 0.5)) at = MAX(from, 0);
    begun = true;
    return CMTimeMakeWithSeconds(at, SCALE);
}

- (CMSampleBufferRef)next {
    if (encoder) return [self nextEncoded];
    CMSampleBufferRef s;
    // The reader also hands over buffers without a picture.
    while ((s = [output copyNextSampleBuffer]) && CMSampleBufferGetNumSamples(s) == 0) CFRelease(s);
    if (!s) return s;
    CMSampleTimingInfo t;
    CMSampleBufferGetSampleTimingInfo(s, 0, &t);
    if (shift == 0 && from == 0 && (begun || CMTimeGetSeconds(t.presentationTimeStamp) <= 0)) {
        begun = true;
        return s;
    }
    double late = CMTimeGetSeconds(t.presentationTimeStamp) - CMTimeGetSeconds(t.decodeTimeStamp);
    t.presentationTimeStamp = [self place:t.presentationTimeStamp];
    if (CMTIME_IS_VALID(t.decodeTimeStamp)) t.decodeTimeStamp = CMTimeMakeWithSeconds(CMTimeGetSeconds(t.presentationTimeStamp) - late, SCALE);
    t.duration = kCMTimeInvalid;
    CMSampleBufferRef moved = NULL;
    if (CMSampleBufferCreateCopyWithNewTiming(NULL, s, 1, &t, &moved) != noErr) broken = true;
    CFRelease(s);
    return moved;
}

// White stays white, and what is brighter is pressed together below it.
- (bool)press:(CVPixelBufferRef)film into:(CVPixelBufferRef)canvas {
    CVBufferSetAttachments(canvas, (__bridge CFDictionaryRef)@{
        (id)kCVImageBufferColorPrimariesKey: (id)kCVImageBufferColorPrimaries_ITU_R_709_2,
        (id)kCVImageBufferTransferFunctionKey: (id)kCVImageBufferTransferFunction_ITU_R_709_2,
        (id)kCVImageBufferYCbCrMatrixKey: (id)kCVImageBufferYCbCrMatrix_ITU_R_709_2 }, kCVAttachmentMode_ShouldPropagate);
    CIImage *pressed = [[CIImage imageWithCVPixelBuffer:film] imageByApplyingFilter:@"CIToneMapHeadroom" withInputParameters:@{ @"inputTargetHeadroom": @1 }];
    CIRenderDestination *to = [[CIRenderDestination alloc] initWithPixelBuffer:canvas];
    return [[screen startTaskToRender:pressed toDestination:to error:NULL] waitUntilCompletedAndReturnError:NULL] != nil;
}

- (CMSampleBufferRef)nextEncoded {
    while (!broken) @autoreleasepool {
        @synchronized (encoded) {
            if (encoded.count) {
                CMSampleBufferRef s = (CMSampleBufferRef)CFBridgingRetain(encoded.firstObject);
                [encoded removeObjectAtIndex:0];
                return s;
            }
        }
        if (over) break;
        CMSampleBufferRef s = [output copyNextSampleBuffer];
        if (!s) {
            over = true;
            if (self.failed || VTCompressionSessionCompleteFrames(encoder, kCMTimeInvalid) != noErr) broken = true;
            continue;
        }
        CVPixelBufferRef from_film = CMSampleBufferGetImageBuffer(s), canvas = NULL;
        if (from_film) {
            NSMutableArray *into = encoded;
            CVPixelBufferPoolCreatePixelBuffer(NULL, VTCompressionSessionGetPixelBufferPool(encoder), &canvas);
            bool refused = !canvas || (screen ? ![self press:from_film into:canvas] : VTPixelTransferSessionTransferImage(fit, from_film, canvas) != noErr) ||
                VTCompressionSessionEncodeFrameWithOutputHandler(encoder, canvas, [self place:CMSampleBufferGetPresentationTimeStamp(s)], kCMTimeInvalid, NULL, NULL, ^(OSStatus status, VTEncodeInfoFlags flags, CMSampleBufferRef out) {
                    if (status != noErr || !out || !CMSampleBufferDataIsReady(out)) self->broken = true;
                    else @synchronized (into) { [into addObject:(__bridge id)out]; }
                }) != noErr;
            if (refused) broken = true;
            CVPixelBufferRelease(canvas);
        }
        CFRelease(s);
    }
    return NULL;
}

@end

@implementation Voices

// Rises and falls over 5 ms at both ends of each, or there would be a click.
- (CMSampleBufferRef)more {
    enum { CHUNK = RATE / 4, RAMP = RATE / 200 };
    size_t n = MIN(CHUNK, end - next), size = n * channels * sizeof(float);
    if (n == 0) return NULL;
    float *out = calloc(n * channels, sizeof *out);
    for (int i = 0; i < 2; i++) {
        int64_t a = MAX(next, at[i]), b = MIN(next + (int64_t)n, to[i]);
        if (!tap[i] || a >= b) continue;
        float *v = out + (a - next) * channels;
        [tap[i] pour:v count:b - a];
        for (int64_t k = a; k < b; k++) {
            int64_t near = MIN(k - at[i], to[i] - 1 - k);
            if ((i == 0 && k < to[0] - RAMP) || (i == 1 && k > at[1] + RAMP) || near >= RAMP) continue;
            for (int c = 0; c < channels; c++) v[(k - a) * channels + c] *= near / (float)RAMP;
        }
    }
    AudioStreamBasicDescription d = { RATE, kAudioFormatLinearPCM, kAudioFormatFlagsNativeFloatPacked, 4 * channels, 1, 4 * channels, channels, 32, 0 };
    CMAudioFormatDescriptionRef format;
    CMAudioFormatDescriptionCreate(NULL, &d, 0, NULL, 0, NULL, NULL, &format);
    CMBlockBufferRef bytes;
    CMSampleBufferRef s;
    CMBlockBufferCreateWithMemoryBlock(NULL, out, size, kCFAllocatorMalloc, NULL, 0, size, 0, &bytes);
    CMAudioSampleBufferCreateReadyWithPacketDescriptions(NULL, bytes, format, n, CMTimeMake(next, RATE), NULL, &s);
    CFRelease(bytes);
    CFRelease(format);
    next += n;
    return s;
}

@end

int channels_of(AVAssetTrack *sound) {
    const AudioStreamBasicDescription *d = CMAudioFormatDescriptionGetStreamBasicDescription((__bridge CMAudioFormatDescriptionRef)sound.formatDescriptions.firstObject);
    return d && d->mChannelsPerFrame == 1 ? 1 : 2;
}

// The work.

@interface Joining : Splice {
@public
    NSString *into;
    NSString *room;            // The folder that `into` was made in.
    Join where;
}
@end

@implementation Joining

// Nil when the film is there and cannot be read. Nothing of it may be left out without a word.
- (NSArray<AVAssetTrack *> *)tracksOf:(NSString *)path kind:(AVMediaType)kind {
    if (![NSFileManager.defaultManager fileExistsAtPath:path]) return @[];
    dispatch_semaphore_t loaded = dispatch_semaphore_create(0);
    __block NSArray<AVAssetTrack *> *all;
    // Exact, or a film that was cut short by a crash would be measured by its first piece.
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:path] options:@{ AVURLAssetPreferPreciseDurationAndTimingKey: @YES }];
    [read addObject:asset];
    [asset loadTracksWithMediaType:kind completionHandler:^(NSArray<AVAssetTrack *> *found, NSError *e) {
        all = found;
        dispatch_semaphore_signal(loaded);
    }];
    dispatch_semaphore_wait(loaded, DISPATCH_TIME_FOREVER);
    return all;
}

- (NSError *)work {
    read = [NSMutableArray array];
    NSFileManager *files = NSFileManager.defaultManager;
    NSString *(^of)(NSString *, NSString *) = ^(NSString *folder, NSString *name) { return [folder stringByAppendingPathComponent:name]; };
    AVAssetTrack *screen[2], *camera[2];
    NSString *folders[2] = { first, second };
    // Which sound track is which goes by what each recording says it has.
    bool says_filmed[2] = { where.filmed_a, where.filmed_b }, has[2][2] = { { where.system_a, where.mic_a }, { where.system_b, where.mic_b } };
    NSArray<AVAssetTrack *> *heard[2];
    double bytes = 0;
    for (int i = 0; i < 2; i++) {
        NSArray<AVAssetTrack *> *filmed = [self tracksOf:of(folders[i], @"camera.mov") kind:AVMediaTypeVideo];
        screen[i] = [self tracksOf:of(folders[i], @"screen.mov") kind:AVMediaTypeVideo].firstObject;
        camera[i] = filmed.firstObject;
        heard[i] = [self tracksOf:of(folders[i], @"screen.mov") kind:AVMediaTypeAudio];
        if (!screen[i] || !filmed || !heard[i]) return torn(folders[i]);
        if (says_filmed[i] && !camera[i]) return missing(@"The film of the camera", folders[i]);
        if (has[i][TRACK_SYSTEM] && heard[i].count < 1) return missing(@"The sound of the Mac", folders[i]);
        if (has[i][TRACK_MIC] && heard[i].count < 1 + has[i][TRACK_SYSTEM]) return missing(@"The sound of the microphone", folders[i]);
        for (AVAssetTrack *t in @[ screen[i], camera[i] ?: NSNull.null ]) {
            if (t == (id)NSNull.null) continue;
            AVAssetTrack *like = t == camera[i] ? camera[0] ?: t : screen[0];
            CGSize a = like.naturalSize, b = t.naturalSize;
            bytes += t.totalSampleDataLength * MAX(1, a.width * a.height / (b.width * b.height));
        }
    }
    // The sound is 48 kB a second at most, and the disk needs air.
    bytes += where.to * 48e3 + 50e6;
    struct statfs disk;
    if (statfs(first.fileSystemRepresentation, &disk) == 0 && (double)disk.f_bavail * disk.f_bsize < bytes)
        return because([NSString stringWithFormat:@"The disk is too full for both in one. That takes %.1f GB.", bytes / 1e9]);

    // On the disk of the first, and the system empties it after a crash.
    NSError *error;
    room = [files URLForDirectory:NSItemReplacementDirectory inDomain:NSUserDomainMask appropriateForURL:[NSURL fileURLWithPath:first] create:YES error:&error].path;
    if (!room) return error;
    into = of(room, first.lastPathComponent);
    if (![files createDirectoryAtPath:into withIntermediateDirectories:NO attributes:nil error:&error]) return error;

    NSSet *left = [NSSet setWithObjects:anew count:sizeof anew / sizeof *anew];
    for (NSString *name in [files contentsOfDirectoryAtPath:first error:&error])
        // What waits for the edit of the first is in the edit of both already.
        if (![left containsObject:name] && ![name hasPrefix:@"waiting-"] && ![files copyItemAtPath:of(first, name) toPath:of(into, name) error:&error]) return error;
    if (![self pointers:&error]) return error;

    NSMutableArray<Voices *> *sound = [NSMutableArray array];
    for (int kind = TRACK_SYSTEM; kind <= TRACK_MIC; kind++) {
        if (!has[0][kind] && !has[1][kind]) continue;
        Voices *v = [Voices new];
        // A microphone gives one, a movie that was brought in may have two.
        v->channels = kind == TRACK_SYSTEM ? 2 : 1;
        v->end = llround(where.to * RATE);
        AVAssetTrack *own[2] = {};
        for (int i = 0; i < 2; i++) {
            NSUInteger n = kind == TRACK_MIC && has[i][TRACK_SYSTEM];
            if (has[i][kind]) own[i] = heard[i][n], v->channels = MAX(v->channels, channels_of(own[i]));
            v->at[i] = i ? llround(where.at * RATE) : 0;
            v->to[i] = i ? v->end : llround(where.end * RATE);
        }
        for (int i = 0; i < 2; i++) if (own[i]) v->tap[i] = [[Tap alloc] initWithTrack:own[i] channels:v->channels];
        [sound addObject:v];
    }

    NSMutableArray<Pictures *> *shown = [NSMutableArray array], *faces = [NSMutableArray array];
    for (int i = 0; i < 2; i++) {
        CMVideoFormatDescriptionRef like = (__bridge CMVideoFormatDescriptionRef)screen[0].formatDescriptions.firstObject;
        [shown addObject:[[Pictures alloc] initWithTrack:screen[i] camera:false shift:i ? where.at : 0 from:i ? where.at : 0 like:like quality:0.85]];
        whole += shown.lastObject->weight * (i ? where.to - where.at : where.end);
        if (!camera[i]) continue;
        like = (__bridge CMVideoFormatDescriptionRef)(camera[0] ?: camera[1]).formatDescriptions.firstObject;
        // Without one in the first, the film begins with that of the second.
        double shift = i ? where.at + where.cam_b - where.cam : 0;
        [faces addObject:[[Pictures alloc] initWithTrack:camera[i] camera:true shift:shift from:i ? where.at - where.cam : 0 like:like quality:0.75]];
        whole += faces.lastObject->weight * CMTimeGetSeconds(camera[i].timeRange.duration);
    }
    double end = camera[1] ? CMTimeGetSeconds(CMTimeRangeGetEnd(camera[1].timeRange)) + where.at + where.cam_b - where.cam : CMTimeGetSeconds(CMTimeRangeGetEnd(camera[0].timeRange));
    if (!(error = [self write:of(into, @"screen.mov") pictures:shown sound:sound until:where.to]) && faces.count)
        error = [self write:of(into, @"camera.mov") pictures:faces sound:@[] until:end];
    return error;
}

// The pointer pictures of both, those of the second under new numbers.
- (bool)pointers:(NSError **)error {
    NSMutableString *list = [NSMutableString string];
    for (int i = 0; i < 2; i++) {
        NSString *folder = i ? second : first;
        NSString *own = [NSString stringWithContentsOfFile:[folder stringByAppendingPathComponent:@"cursors.txt"] encoding:NSUTF8StringEncoding error:NULL];
        for (NSString *line in [own componentsSeparatedByString:@"\n"]) {
            unsigned n;
            int rest;
            // No event of the first has a number from there on.
            if (sscanf(line.UTF8String, "%u%n", &n, &rest) != 1 || (!i && n >= where.cursors)) continue;
            [list appendFormat:@"%u%@\n", n + (i ? where.cursors : 0), [line substringFromIndex:rest]];
            if (!i) continue;
            NSString *from = [folder stringByAppendingPathComponent:[NSString stringWithFormat:@"cursor-%u.png", n]];
            NSString *to = [into stringByAppendingPathComponent:[NSString stringWithFormat:@"cursor-%u.png", n + where.cursors]];
            [NSFileManager.defaultManager removeItemAtPath:to error:NULL];
            if ([NSFileManager.defaultManager fileExistsAtPath:from] && ![NSFileManager.defaultManager copyItemAtPath:from toPath:to error:error]) return false;
        }
    }
    return [list writeToFile:[into stringByAppendingPathComponent:@"cursors.txt"] atomically:NO encoding:NSUTF8StringEncoding error:error];
}

- (void)clear {
    if (into) [NSFileManager.defaultManager removeItemAtPath:room error:NULL];
    // Nobody but the owner throws away a recording that was swapped in there.
    else if (room) rmdir(room.fileSystemRepresentation);
}

@end

@implementation Splice

- (NSError *)write:(NSString *)path pictures:(NSArray<Pictures *> *)pictures sound:(NSArray<Voices *> *)sound until:(double)end {
    NSError *error;
    AVAssetWriter *writer = [AVAssetWriter assetWriterWithURL:[NSURL fileURLWithPath:path] fileType:AVFileTypeQuickTimeMovie error:&error];
    if (!writer) return error;
    AVAssetWriterInput *video = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:nil];
    video.mediaTimeScale = SCALE;
    [writer addInput:video];
    NSMutableArray<AVAssetWriterInput *> *inputs = [NSMutableArray arrayWithObject:video];
    for (Voices *v in sound) {
        [inputs addObject:[AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeAudio outputSettings:@{
            AVFormatIDKey: @(kAudioFormatMPEG4AAC), AVSampleRateKey: @(RATE), AVNumberOfChannelsKey: @(v->channels), AVEncoderBitRateKey: @(128000 * v->channels) }]];
        [writer addInput:inputs.lastObject];
    }
    if (![writer startWriting]) return writer.error;
    [writer startSessionAtSourceTime:kCMTimeZero];

    // The writer holds one track back until the others have caught up, so each is fed by itself.
    dispatch_group_t fed = dispatch_group_create();
    __block _Atomic bool quit = false;
    NSMutableArray<dispatch_queue_t> *queues = [NSMutableArray array];
    for (NSUInteger i = 0; i < inputs.count; i++) {
        AVAssetWriterInput *input = inputs[i];
        Voices *voice = i ? sound[i - 1] : nil;
        __block NSUInteger part = 0;
        __block double last = 0;
        CMSampleBufferRef (^next)(void) = ^CMSampleBufferRef {
            if (voice) return [voice more];
            for (; part < pictures.count; part++) {
                CMSampleBufferRef s = [pictures[part] next];
                if (s || pictures[part].failed) return s;
            }
            return NULL;
        };
        dispatch_group_enter(fed);
        __block bool over = false;
        [queues addObject:dispatch_queue_create("bloodshot.join", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0))];
        [input requestMediaDataWhenReadyOnQueue:queues.lastObject usingBlock:^{
            while (!over && !quit && input.readyForMoreMediaData) @autoreleasepool {
                CMSampleBufferRef s = self->stop ? NULL : next();
                if (s && !voice) {
                    double at = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(s));
                    self->done += MAX(at - last, 0) * pictures[part]->weight;
                    last = at;
                }
                over = !s || ![input appendSampleBuffer:s];
                if (s) CFRelease(s);
                if (!over) continue;
                [input markAsFinished];
                dispatch_group_leave(fed);
            }
        }];
    }
    // A writer that has failed, on a full disk for one, asks for nothing more.
    while (dispatch_group_wait(fed, dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_MSEC)) && !stop && writer.status == AVAssetWriterStatusWriting) {}
    quit = true;
    for (dispatch_queue_t q in queues) dispatch_sync(q, ^{});
    for (NSUInteger i = 0; i < pictures.count; i++) if (pictures[i].failed) error = torn(pictures.count > 1 && !i ? first : second);
    for (Voices *v in sound) for (int i = 0; i < 2; i++) if (v->tap[i] && v->tap[i]->torn) error = torn(i ? second : first);
    if (error || stop || writer.status != AVAssetWriterStatusWriting) {
        error = writer.error ?: error;
        [writer cancelWriting];
        return error;
    }
    dispatch_semaphore_t closed = dispatch_semaphore_create(0);
    [writer endSessionAtSourceTime:CMTimeMakeWithSeconds(end, SCALE)];
    [writer finishWritingWithCompletionHandler:^{ dispatch_semaphore_signal(closed); }];
    dispatch_semaphore_wait(closed, DISPATCH_TIME_FOREVER);
    return writer.status == AVAssetWriterStatusCompleted ? nil : writer.error;
}

@end

static Joining *joining;

void lens_join(const Join *where, Bytes first, size_t n, Bytes second, size_t m) {
    lens_join_stop();
    Joining *j = joining = [Joining new];
    j->first = text(first, n), j->second = text(second, m), j->where = *where;
    j->phase = WORKING;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *error = [j work];
        if (error || j->stop) [j clear];
        if (error && !j->stop) lens_fail(error.localizedDescription.UTF8String);
        j->phase = error || j->stop ? FAILED : DONE;
        // Stopped at the last moment, after it was looked at.
        if (j->stop) [j clear];
    });
}

void lens_join_stop(void) {
    if (!joining) return;
    joining->stop = true;
    if (joining->phase == DONE) [joining clear];
    joining = nil;
}

void lens_joined(Job *out) {
    *out = joining ? (Job) { .phase = joining->phase, .progress = joining->phase == DONE ? 1 : fmin(joining->done / fmax(joining->whole, 1), 1) } : (Job) {};
}

size_t lens_join_dir(uint8_t *out, size_t cap) {
    if (!joining || joining->phase != DONE) return 0;
    NSData *path = [joining->into dataUsingEncoding:NSUTF8StringEncoding];
    if (path.length > cap) return 0;
    memcpy(out, path.bytes, path.length);
    return path.length;
}

// Whether what lies at `path` is on the disk. `through` for its own memory too, which empties everything before.
static bool settled(NSString *path, bool through) {
    int fd = open(path.fileSystemRepresentation, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return false;
    bool ok = (through && !fcntl(fd, F_FULLFSYNC)) || !fsync(fd) || errno == ENOTSUP || errno == EINVAL;
    int why = errno;
    close(fd);
    errno = why;
    return ok;
}

bool lens_swap(Bytes made, size_t n, Bytes dir, size_t m) {
    NSString *from = text(made, n), *to = text(dir, m);
    NSError *error;
    // On the disk itself before the old one goes, should the power fail.
    NSArray<NSString *> *names = [NSFileManager.defaultManager contentsOfDirectoryAtPath:from error:&error];
    bool ok = names != nil;
    for (NSString *name in names) ok = ok && settled([from stringByAppendingPathComponent:name], false);
    if (ok && settled(from, true) && !renamex_np(from.fileSystemRepresentation, to.fileSystemRepresentation, RENAME_SWAP)) {
        if ([joining->into isEqual:from]) joining->into = nil;
        return true;
    }
    NSString *why = error ? error.localizedDescription : [NSString stringWithFormat:@"%s.", strerror(errno)];
    lens_fail([@"The recording can't be replaced. " stringByAppendingString:why].UTF8String);
    return false;
}

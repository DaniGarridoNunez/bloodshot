// Export: decodes, draws, encodes and mixes at the same time. The writer pulls, so whichever part is
// slowest sets the pace and nothing piles up.
#import "compose.h"
#import "encode.h"
#include <copyfile.h>
#include <sys/stat.h>

// One export, from the call that asks for it until its file is in place.
@interface Work : NSObject {
@public
    Export e;
    NSString *bench;           // Where it is to be made.
    NSString *folder;          // Where it is made.
    NSString *file;
    NSString *path;            // Where the finished file goes, and once it is there, where it is. Read only after `placed`.
    bool over;                 // It replaces what is there.
    dispatch_semaphore_t placed;
    NSString *refused;         // Why it cannot go there. Read only after `stop`.
    Plan *plan;
    _Atomic uint32_t phase;
    _Atomic float progress;
    _Atomic bool stop;
}
@end
@implementation Work
@end

static Work *job;

// A frame the GPU is working on.
typedef struct {
    CVPixelBufferRef buffer;
    id<MTLCommandBuffer> work;
} Slot;

enum { SLOTS = 4 };

typedef struct {
    OSType pixels;
    AVFileType file;
    AVVideoCodecType codec;
    int bits, rows;
    double density;            // Bits a second against HEVC for the same picture.
} Kind;

static Kind kind(uint32_t codec) {
    switch (codec) {
        // Ten bits, so that a soft backdrop has no steps in it even after the encoder drops the grain.
        case HEVC: return (Kind) { kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange, AVFileTypeMPEG4, AVVideoCodecTypeHEVC, 10, 2, 1 };
        case H264: return (Kind) { kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, AVFileTypeMPEG4, AVVideoCodecTypeH264, 8, 2, 1.6 };
        default: return (Kind) { kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange, AVFileTypeQuickTimeMovie, AVVideoCodecTypeAppleProRes422HQ, 10, 1, 0 };
    }
}

// Bits a second. Screens are still most of the time but every edge in them counts: 4K at 60 goes from
// 14 to 110 Mbit, 1080p at 60 from 4 to 32.
static double bit_rate(const Export *e) {
    double pixels = pow((double)e->w * e->h / (3840.0 * 2160), 0.9) * pow(e->fps / 60.0, 0.6);
    return pixels * 14e6 * pow(110.0 / 14, e->quality) * kind(e->codec).density;
}

static NSDictionary *video_settings(const Export *e) {
    Kind k = kind(e->codec);
    NSMutableDictionary *s = [@{
        AVVideoCodecKey: k.codec, AVVideoWidthKey: @(e->w), AVVideoHeightKey: @(e->h),
        // The pixels are sRGB, and saying so is what makes players show them as drawn.
        AVVideoColorPropertiesKey: @{ AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_IEC_sRGB, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2 },
    } mutableCopy];
    if (e->codec != PRORES) s[AVVideoCompressionPropertiesKey] = @{
        AVVideoAverageBitRateKey: @(bit_rate(e)),
        AVVideoProfileLevelKey: e->codec == HEVC ? (__bridge NSString *)kVTProfileLevel_HEVC_Main10_AutoLevel : AVVideoProfileLevelH264HighAutoLevel,
        AVVideoExpectedSourceFrameRateKey: @(e->fps),
        AVVideoMaxKeyFrameIntervalDurationKey: @2,
        AVVideoAllowFrameReorderingKey: @YES,
        // HEVC goes from 58 to 95 frames of 4K a second on an M4 Pro for the same picture.
        (id)kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality: @YES,
    };
    return s;
}

// The matrix from encoded RGB to 709 video range codes.
static Planes planes(const Kind *k) {
    double unit = 1 << (k->bits - 8), y = 219 * unit, c = 224 * unit;
    return (Planes) {
        .y = { 0.2126 * y, 0.7152 * y, 0.0722 * y, 16 * unit },
        .cb = { -0.2126 / 1.8556 * c, -0.7152 / 1.8556 * c, 0.5 * c, 128 * unit },
        .cr = { 0.5 * c, -0.7152 / 1.5748 * c, -0.0722 / 1.5748 * c, 128 * unit },
        .scale = k->bits == 8 ? 1 / 255.0 : 64 / 65535.0,
        .rows = k->rows,
    };
}

static NSString *const unreadable = @"The recording cannot be read.";

static NSString *size_text(double bytes) { return [NSByteCountFormatter stringFromByteCount:bytes countStyle:NSByteCountFormatterCountStyleFile]; }

static NSString *reason(NSError *e) {
    if (e.code == AVErrorDiskFull || ([e.domain isEqual:NSPOSIXErrorDomain] && e.code == ENOSPC) || ([e.domain isEqual:NSCocoaErrorDomain] && e.code == NSFileWriteOutOfSpaceError)) return @"The disk is full. Free some space or save somewhere else.";
    return [NSString stringWithFormat:@"The video could not be written. %@", e.localizedDescription ?: @""];
}

static NSString *trouble(int code) { return reason([NSError errorWithDomain:NSPOSIXErrorDomain code:code userInfo:nil]); }

// Why the disk of `folder` has no room for the video, or nil.
static NSString *crowded(Work *j, NSString *folder) {
    // ProRes 422 HQ runs at about 3.5 bits a pixel. A GIF rarely passes one.
    double seconds = j->plan.duration, pixels = (double)j->e.w * j->e.h * j->e.fps * seconds;
    double need = j->e.codec == PRORES ? pixels * 3.5 / 8 : j->e.codec == GIF ? 0 : bit_rate(&j->e) * seconds / 8;
    struct stat st;
    // Once it is made, its size is known.
    if (j->phase == FINISHING && !stat(j->file.fileSystemRepresentation, &st)) need = st.st_size;
    NSNumber *room;
    NSURL *disk = [NSURL fileURLWithPath:folder];
    [disk getResourceValue:&room forKey:NSURLVolumeAvailableCapacityForImportantUsageKey error:NULL];
    // Only the Mac's own disk can say what it would clear away.
    if (room.doubleValue <= 0) [disk getResourceValue:&room forKey:NSURLVolumeAvailableCapacityKey error:NULL];
    // Not every volume can say.
    if (room.doubleValue > 0 && need > room.doubleValue) return [NSString stringWithFormat:@"This video needs about %@ and only %@ is free. Free some space or save somewhere else.", size_text(need), size_text(room.doubleValue)];
    return nil;
}

static bool same_disk(NSString *a, NSString *b) {
    struct stat x, y;
    return !stat(a.fileSystemRepresentation, &x) && !stat(b.fileSystemRepresentation, &y) && x.st_dev == y.st_dev;
}

// Why the video made in `made` cannot go where it was asked to go, or nil.
static NSString *refusal(Work *j, NSString *made) {
    NSString *folder = j->path.stringByDeletingLastPathComponent;
    struct stat st;
    if (stat(folder.fileSystemRepresentation, &st) || !S_ISDIR(st.st_mode)) return [NSString stringWithFormat:@"The folder “%@” does not exist any more.", folder.lastPathComponent];
    if (access(folder.fileSystemRepresentation, W_OK)) return [NSString stringWithFormat:@"Bloodshot may not save in “%@”. Choose another folder.", folder.lastPathComponent];
    return same_disk(folder, made) ? nil : crowded(j, folder);
}

// Runs one input of the writer on its own queue. `next` appends one piece and returns false after the
// last one.
static dispatch_queue_t pump(AVAssetWriterInput *input, dispatch_group_t group, Work *j, bool (^next)(void)) {
    dispatch_queue_t queue = dispatch_queue_create("bloodshot.export", DISPATCH_QUEUE_SERIAL);
    dispatch_group_enter(group);
    __block bool over = false;
    [input requestMediaDataWhenReadyOnQueue:queue usingBlock:^{
        while (!over && input.readyForMoreMediaData) @autoreleasepool {
            if (!j->stop && next()) continue;
            over = true;
            if (!j->stop) [input markAsFinished];
            dispatch_group_leave(group);
        }
    }];
    return queue;
}

// Two tracks at up to twice their volume can pass full scale. Bends the peaks instead of cutting them.
static void soften(CMSampleBufferRef s) {
    CMBlockBufferRef bytes = CMSampleBufferGetDataBuffer(s);
    size_t size = bytes ? CMBlockBufferGetDataLength(bytes) : 0;
    const float knee = 0.8f;
    float *v;
    for (size_t at = 0, run; at < size; at += run) {
        if (CMBlockBufferGetDataPointer(bytes, at, &run, NULL, (char **)&v) != noErr) return;
        for (size_t i = 0; i < run / sizeof *v; i++) {
            float over = fabsf(v[i]) - knee;
            if (over > 0) v[i] = copysignf(knee + (1 - knee) * tanhf(over / (1 - knee)), v[i]);
        }
    }
}

// Returns why it failed, or nil when it was done or stopped.
static NSString *write_movie(Work *j, Take *take) {
    const Export *e = &j->e;
    Kind k = kind(e->codec);
    NSError *error;
    AVAssetWriter *writer = [AVAssetWriter assetWriterWithURL:[NSURL fileURLWithPath:j->file] fileType:k.file error:&error];
    if (!writer) return reason(error);
    writer.shouldOptimizeForNetworkUse = YES;

    AVAssetWriterInput *video = picture_input(video_settings(e), &error);
    if (!video) return reason(error);
    NSDictionary *attrs = @{ (id)kCVPixelBufferPixelFormatTypeKey: @(k.pixels), (id)kCVPixelBufferWidthKey: @(e->w), (id)kCVPixelBufferHeightKey: @(e->h),
                             (id)kCVPixelBufferIOSurfacePropertiesKey: @{}, (id)kCVPixelBufferMetalCompatibilityKey: @YES };
    AVAssetWriterInputPixelBufferAdaptor *adaptor = [AVAssetWriterInputPixelBufferAdaptor assetWriterInputPixelBufferAdaptorWithAssetWriterInput:video sourcePixelBufferAttributes:attrs];
    // The adaptor has a pool as well. It goes when the writer fails, on a full disk for one, whoever is using it.
    CVPixelBufferPoolRef own = NULL;
    CVPixelBufferPoolCreate(NULL, NULL, (__bridge CFDictionaryRef)attrs, &own);
    id pool = CFBridgingRelease(own);
    [writer addInput:video];

    AVMutableAudioMix *mix;
    error = nil;
    AVMutableComposition *sound = cut_sound(j->plan, take, &mix, &error);
    AVAssetReader *reader = sound ? [AVAssetReader assetReaderWithAsset:sound error:&error] : nil;
    if (error) return unreadable;
    AVAssetReaderAudioMixOutput *mixed;
    AVAssetWriterInput *audio;
    if (reader) {
        NSDictionary *pcm = @{ AVFormatIDKey: @(kAudioFormatLinearPCM), AVSampleRateKey: @48000, AVNumberOfChannelsKey: @2, AVLinearPCMBitDepthKey: @32, AVLinearPCMIsFloatKey: @YES, AVLinearPCMIsBigEndianKey: @NO, AVLinearPCMIsNonInterleaved: @NO };
        mixed = [AVAssetReaderAudioMixOutput assetReaderAudioMixOutputWithAudioTracks:sound.tracks audioSettings:pcm];
        mixed.audioMix = mix;
        mixed.audioTimePitchAlgorithm = AVAudioTimePitchAlgorithmSpectral;
        [reader addOutput:mixed];
        if (![reader startReading]) return unreadable;
        audio = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeAudio outputSettings:@{ AVFormatIDKey: @(kAudioFormatMPEG4AAC), AVSampleRateKey: @48000, AVNumberOfChannelsKey: @2, AVEncoderBitRateKey: @256000 }];
        [writer addInput:audio];
    }
    if (![writer startWriting]) return reason(writer.error);
    [writer startSessionAtSourceTime:kCMTimeZero];

    double dt = 1.0 / e->fps;
    int64_t frames = [j->plan pictures:e->fps];
    Feed *feed = [[Feed alloc] initWithPlan:j->plan take:take every:dt];
    Renderer *renderer = [Renderer new];
    Planes to = planes(&k);
    id<MTLComputePipelineState> split = kernel_state(@"planes");
    MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA16Float width:e->w height:e->h mipmapped:NO];
    d.usage = MTLTextureUsageShaderRead | MTLTextureUsageRenderTarget;
    d.storageMode = MTLStorageModePrivate;
    id<MTLTexture> canvas = [gpu() newTextureWithDescriptor:d];
    MTLPixelFormat luma = k.bits == 8 ? MTLPixelFormatR8Unorm : MTLPixelFormatR16Unorm, chroma = k.bits == 8 ? MTLPixelFormatRG8Unorm : MTLPixelFormatRG16Unorm;
    NSDictionary *tags = @{ (id)kCVImageBufferColorPrimariesKey: (id)kCVImageBufferColorPrimaries_ITU_R_709_2, (id)kCVImageBufferTransferFunctionKey: (id)kCVImageBufferTransferFunction_sRGB,
                            (id)kCVImageBufferYCbCrMatrixKey: (id)kCVImageBufferYCbCrMatrix_ITU_R_709_2, (id)kCVImageBufferChromaLocationTopFieldKey: (id)kCVImageBufferChromaLocation_Left };

    __block NSString *failure = nil, *deaf = nil;
    __block int64_t begun = 0, done = 0;
    Slot *slots = calloc(SLOTS, sizeof *slots);
    dispatch_group_t group = dispatch_group_create();
    dispatch_queue_t drawing = pump(video, group, j, ^bool {
        // The GPU stays a few frames ahead of the encoder.
        while (begun < frames && begun < done + SLOTS) {
            Still *screen, *camera;
            if (![feed at:begun * dt screen:&screen camera:&camera]) {
                failure = unreadable;
                return false;
            }
            CVPixelBufferRef buffer = NULL;
            if (!pool || CVPixelBufferPoolCreatePixelBuffer(NULL, (__bridge CVPixelBufferPoolRef)pool, &buffer) != kCVReturnSuccess) {
                failure = @"There is not enough memory. Close some programs and export again.";
                return false;
            }
            CVBufferSetAttachments(buffer, (__bridge CFDictionaryRef)tags, kCVAttachmentMode_ShouldPropagate);
            id<MTLCommandBuffer> work = [renderer->queue commandBuffer];
            [renderer draw:begun * dt every:dt plan:j->plan take:take screen:screen camera:camera into:canvas on:work];
            id<MTLComputeCommandEncoder> c = [work computeCommandEncoder];
            [c setComputePipelineState:split];
            [c setBytes:&to length:sizeof to atIndex:0];
            [c setTexture:canvas atIndex:0];
            [c setTexture:plane_texture(buffer, 0, luma) atIndex:1];
            [c setTexture:plane_texture(buffer, 1, chroma) atIndex:2];
            [c dispatchThreads:MTLSizeMake(e->w / 2, e->h / k.rows, 1) threadsPerThreadgroup:MTLSizeMake(32, 16, 1)];
            [c endEncoding];
            [work commit];
            slots[begun++ % SLOTS] = (Slot) { buffer, work };
        }
        if (done == frames) return false;
        Slot *s = &slots[done % SLOTS];
        [s->work waitUntilCompleted];
        if (s->work.status == MTLCommandBufferStatusError) {
            failure = @"The Mac's graphics gave up. Close some programs and export again.";
            return false;
        }
        bool ok = [adaptor appendPixelBuffer:s->buffer withPresentationTime:CMTimeMake(done, e->fps)];
        CVPixelBufferRelease(s->buffer);
        *s = (Slot) {};
        done++;
        j->progress = (float)done / frames;
        return ok;
    });
    dispatch_queue_t mixing = !audio ? nil : pump(audio, group, j, ^bool {
        CMSampleBufferRef s = [mixed copyNextSampleBuffer];
        if (!s && reader.status == AVAssetReaderStatusFailed) deaf = unreadable;
        if (!s) return false;
        soften(s);
        bool ok = [audio appendSampleBuffer:s];
        CFRelease(s);
        return ok;
    });
    // A stop has to get through even when no input asks for more.
    while (dispatch_group_wait(group, dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_MSEC)) && !j->stop && writer.status == AVAssetWriterStatusWriting) {}
    [feed stop];
    if (j->stop || failure || deaf || writer.status != AVAssetWriterStatusWriting) {
        NSString *why = failure ?: deaf ?: writer.status == AVAssetWriterStatusFailed ? reason(writer.error) : nil;
        // After this no piece is begun, and the one being made is waited for.
        j->stop = true;
        dispatch_sync(drawing, ^{});
        if (mixing) dispatch_sync(mixing, ^{});
        [writer cancelWriting];
        [reader cancelReading];
        for (int i = 0; i < SLOTS; i++) CVPixelBufferRelease(slots[i].buffer), slots[i] = (Slot) {};
        free(slots);
        return why;
    }
    free(slots);
    j->phase = FINISHING;
    [writer endSessionAtSourceTime:CMTimeMake(frames, e->fps)];
    dispatch_semaphore_t closed = dispatch_semaphore_create(0);
    [writer finishWritingWithCompletionHandler:^{ dispatch_semaphore_signal(closed); }];
    dispatch_semaphore_wait(closed, DISPATCH_TIME_FOREVER);
    return writer.status == AVAssetWriterStatusCompleted ? nil : reason(writer.error);
}

static NSString *write_animation(Work *j, Take *take) {
    FILE *file = fopen(j->file.fileSystemRepresentation, "wb");
    // GIF counts in hundredths, and few viewers go faster than this.
    j->e.fps = MIN(j->e.fps, 25u);
    Feed *feed = [[Feed alloc] initWithPlan:j->plan take:take every:1.0 / j->e.fps];
    bool ok = file && write_gif(feed, &j->e, file, &j->progress, &j->stop);
    int why = errno;
    [feed stop];
    if (file && fclose(file)) ok = false, why = errno;
    return ok || j->stop ? nil : trouble(why);
}

// Waits for what is made from the recording in the background and seen or heard in this export.
static NSString *made_ready(Work *j, Take *take) {
    if (take->voice && j->plan->clean && j->e.codec != GIF) {
        [take->voice again];
        [take->voice wait:&j->stop];
        if (take->voice.job.phase == FAILED) return @"The voice could not be cleaned. Turn that off to export it as it was recorded.";
    }
    if (j->plan->song && j->e.codec != GIF) {
        [j->plan->song wait:&j->stop];
        if (j->plan->song.job.phase == FAILED) return @"The song cannot be read. Choose it again, or take it out of the video.";
        AVAssetTrack *over = speaker(j->plan, take);
        if (over) [[Wave of:over in:take] wait:&j->stop];
    }
    if (j->e.codec != GIF) for (Spoke *s in j->plan->spokes) {
        [s wait:&j->stop];
        if (s.lost) return @"What was said over the video cannot be read. Say it again, or delete it.";
    }
    if (!take->matte || ![j->plan cuts_out]) return nil;
    [take->matte make];
    [take->matte wait:&j->stop];
    // The room behind somebody must not get out because it could not be found.
    return take->matte.job.phase == FAILED ? @"The background of the camera could not be found. Show the camera as it is, or hide it." : nil;
}

// Until it is known where the video goes, or nobody wants it any more.
static void wait_for_place(Work *j) {
    while (!j->stop && dispatch_semaphore_wait(j->placed, dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_MSEC))) {}
}

// A folder on the disk of `path` that the system empties after a crash.
static NSString *folder_beside(NSString *path, NSError **error) {
    return [NSFileManager.defaultManager URLForDirectory:NSItemReplacementDirectory inDomain:NSUserDomainMask appropriateForURL:[NSURL fileURLWithPath:path] create:YES error:error].path;
}

static int copying(int what, int stage, copyfile_state_t state, const char *from, const char *to, void *work) {
    Work *j = (__bridge Work *)work;
    off_t done = 0;
    struct stat st;
    if (what == COPYFILE_COPY_DATA && !copyfile_state_get(state, COPYFILE_STATE_COPIED, &done) && !stat(from, &st) && st.st_size) j->progress = (float)done / st.st_size;
    return j->stop ? COPYFILE_QUIT : COPYFILE_CONTINUE;
}

// Takes the name at `path` with an empty file, or the next one with a number that nobody has. Works on every disk,
// unlike a rename that refuses to replace. Nil when none can be made, and `errno` says why.
static NSString *reserve(NSString *path) {
    NSString *name = path;
    for (int n = 2;; n++) {
        int file = open(name.fileSystemRepresentation, O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC, 0644);
        if (file >= 0) return close(file), name;
        if (errno != EEXIST) return nil;
        name = [NSString stringWithFormat:@"%@ (%d).%@", path.stringByDeletingPathExtension, n, path.pathExtension];
    }
}

// Puts the finished video where it goes, in one step and whole.
static NSString *deliver(Work *j) {
    NSString *why = refusal(j, j->folder), *there = nil, *file = j->file;
    if (why) return why;
    if (!same_disk(j->folder, j->path.stringByDeletingLastPathComponent)) {
        NSError *error;
        there = folder_beside(j->path, &error);
        if (!there) return reason(error);
        file = [there stringByAppendingPathComponent:j->file.lastPathComponent];
        j->progress = 0;
        copyfile_state_t state = copyfile_state_alloc();
        copyfile_state_set(state, COPYFILE_STATE_STATUS_CB, copying);
        copyfile_state_set(state, COPYFILE_STATE_STATUS_CTX, (__bridge void *)j);
        if (copyfile(j->file.fileSystemRepresentation, file.fileSystemRepresentation, state, COPYFILE_DATA | COPYFILE_STAT) && !j->stop) why = trouble(errno);
        copyfile_state_free(state);
    }
    if (!why && !j->stop) {
        NSString *place = j->over ? j->path : reserve(j->path);
        if (!place || rename(file.fileSystemRepresentation, place.fileSystemRepresentation)) {
            why = trouble(errno);
            if (place && !j->over) unlink(place.fileSystemRepresentation);
        } else j->path = place;
    }
    if (there) [NSFileManager.defaultManager removeItemAtPath:there error:NULL];
    return why;
}

void lens_export(const Export *e, Bytes bench, size_t n) {
    // One after the other, because one that was cancelled needs a moment to clear the bench.
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ queue = dispatch_queue_create("bloodshot.exports", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0)); });
    Work *j = job = [Work new];
    j->e = *e;
    j->plan = open_plan;
    j->placed = dispatch_semaphore_create(0);
    j->bench = text(bench, n);
    j->phase = WORKING;
    Opening *o = opening;
    dispatch_async(queue, ^{
        dispatch_sync(loading(), ^{});
        NSFileManager *files = NSFileManager.defaultManager;
        NSError *error;
        NSString *why = !o.take || j->plan.count == 0 ? @"There is nothing to export." : nil;
        if (!why) {
            j->folder = [files createDirectoryAtPath:j->bench withIntermediateDirectories:YES attributes:nil error:&error] ? j->bench : nil;
            if (!j->folder || crowded(j, j->folder)) {
                // Then it is made on the disk it goes to, which has to be known first.
                [files removeItemAtPath:j->bench error:NULL];
                wait_for_place(j);
                j->folder = j->stop ? nil : folder_beside(j->path, &error);
                why = j->stop ? nil : j->folder ? crowded(j, j->folder) : refusal(j, j->bench) ?: reason(error);
                dispatch_semaphore_signal(j->placed);
            }
        }
        if (!why && !j->stop) why = made_ready(j, o.take);
        if (!why && !j->stop) {
            j->file = [j->folder stringByAppendingPathComponent:@"video"];
            why = j->e.codec == GIF ? write_animation(j, o.take) : write_movie(j, o.take);
        }
        if (!why && !j->stop) {
            j->phase = FINISHING;
            wait_for_place(j);
            if (!j->stop) why = deliver(j);
        }
        if (j->stop && !why) why = j->refused;
        bool cancelled = j->stop && !why;
        // The writer keeps files of its own beside the one it was given, and drops them late.
        if (j->folder) [files removeItemAtPath:j->folder error:NULL];
        if (why) lens_fail(why.UTF8String);
        j->phase = why ? FAILED : cancelled ? IDLE : DONE;
    });
}

void lens_export_to(Bytes path, size_t n, bool over) {
    Work *j = job;
    if (!j) return;
    NSString *to = text(path, n);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        j->path = to, j->over = over;
        // Better now than after all of the work.
        if ((j->refused = refusal(j, j->bench))) j->stop = true;
        dispatch_semaphore_signal(j->placed);
    });
}

size_t lens_export_path(uint8_t *out, size_t cap) {
    NSData *path = job && job->phase == DONE ? [job->path dataUsingEncoding:NSUTF8StringEncoding] : nil;
    if (path.length > cap) return 0;
    memcpy(out, path.bytes, path.length);
    return path.length;
}

void lens_export_cancel(void) {
    if (job) job->stop = true;
}

void lens_job(Job *out) {
    *out = (Job) {};
    if (!job) return;
    struct stat st;
    out->phase = job->phase;
    out->progress = job->progress;
    if (out->phase == DONE && !stat(job->path.fileSystemRepresentation, &st)) out->bytes = st.st_size;
}

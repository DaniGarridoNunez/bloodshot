// Export: decodes, draws, encodes and mixes at the same time. The writer pulls, so whichever part is
// slowest sets the pace and nothing piles up.
#import "compose.h"
#import "encode.h"
#include <sys/stat.h>

// One export, from the call that asks for it until its file is in place.
@interface Work : NSObject {
@public
    Export e;
    NSString *path;
    NSString *folder;          // Everything is made in here. On the target's volume, and the system empties it after a crash.
    NSString *file;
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

static NSString *reason(NSError *e, NSString *path) {
    if (e.code == AVErrorDiskFull || ([e.domain isEqual:NSPOSIXErrorDomain] && e.code == ENOSPC)) return @"The disk is full. Free some space or save somewhere else.";
    return [NSString stringWithFormat:@"“%@” could not be written. %@", path.lastPathComponent, e.localizedDescription ?: @""];
}

static NSString *trouble(int code, NSString *path) { return reason([NSError errorWithDomain:NSPOSIXErrorDomain code:code userInfo:nil], path); }

// Why `j` cannot be saved where it was asked to go, or nil.
static NSString *refusal(Work *j, double seconds) {
    NSString *folder = j->path.stringByDeletingLastPathComponent;
    struct stat st;
    if (stat(folder.fileSystemRepresentation, &st) || !S_ISDIR(st.st_mode)) return [NSString stringWithFormat:@"The folder “%@” does not exist any more.", folder.lastPathComponent];
    if (access(folder.fileSystemRepresentation, W_OK)) return [NSString stringWithFormat:@"Vial may not save in “%@”. Choose another folder.", folder.lastPathComponent];
    // ProRes 422 HQ runs at about 3.5 bits a pixel. A GIF rarely passes one.
    double pixels = (double)j->e.w * j->e.h * j->e.fps * seconds;
    double need = j->e.codec == PRORES ? pixels * 3.5 / 8 : j->e.codec == GIF ? 0 : bit_rate(&j->e) * seconds / 8;
    NSNumber *room;
    [[NSURL fileURLWithPath:folder] getResourceValue:&room forKey:NSURLVolumeAvailableCapacityForImportantUsageKey error:NULL];
    // Not every volume can say.
    if (room.doubleValue > 0 && need > room.doubleValue) return [NSString stringWithFormat:@"This video needs about %@ and only %@ is free. Free some space or save somewhere else.", size_text(need), size_text(room.doubleValue)];
    return nil;
}

// Runs one input of the writer on its own queue. `next` appends one piece and returns false after the
// last one.
static dispatch_queue_t pump(AVAssetWriterInput *input, dispatch_group_t group, Work *j, bool (^next)(void)) {
    dispatch_queue_t queue = dispatch_queue_create("vial.export", DISPATCH_QUEUE_SERIAL);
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
    if (!writer) return reason(error, j->path);
    writer.shouldOptimizeForNetworkUse = YES;

    AVAssetWriterInput *video = picture_input(video_settings(e), &error);
    if (!video) return reason(error, j->path);
    NSDictionary *attrs = @{ (id)kCVPixelBufferPixelFormatTypeKey: @(k.pixels), (id)kCVPixelBufferWidthKey: @(e->w), (id)kCVPixelBufferHeightKey: @(e->h),
                             (id)kCVPixelBufferIOSurfacePropertiesKey: @{}, (id)kCVPixelBufferMetalCompatibilityKey: @YES };
    AVAssetWriterInputPixelBufferAdaptor *adaptor = [AVAssetWriterInputPixelBufferAdaptor assetWriterInputPixelBufferAdaptorWithAssetWriterInput:video sourcePixelBufferAttributes:attrs];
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
    if (![writer startWriting]) return reason(writer.error, j->path);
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
            // A writer that has failed, on a full disk for one, has no pool any more.
            if (!adaptor.pixelBufferPool || CVPixelBufferPoolCreatePixelBuffer(NULL, adaptor.pixelBufferPool, &buffer) != kCVReturnSuccess) {
                failure = reason(writer.error, j->path);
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
        NSString *why = failure ?: deaf ?: writer.status == AVAssetWriterStatusFailed ? reason(writer.error, j->path) : nil;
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
    return writer.status == AVAssetWriterStatusCompleted ? nil : reason(writer.error, j->path);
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
    return ok || j->stop ? nil : trouble(why, j->path);
}

static bool busy(void) { return job && (job->phase == WORKING || job->phase == FINISHING); }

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

bool lens_export(const Export *e, Bytes path, size_t n) {
    // One that was cancelled is gone in a moment.
    for (int i = 0; busy() && job->stop && i < 100; i++) usleep(10000);
    if (busy()) {
        lens_fail("The last export is still being cancelled. Try again in a moment.");
        return false;
    }
    Work *j = job = [Work new];
    j->e = *e;
    j->path = text(path, n);
    j->plan = open_plan;
    j->phase = WORKING;
    NSError *error;
    j->folder = [NSFileManager.defaultManager URLForDirectory:NSItemReplacementDirectory inDomain:NSUserDomainMask appropriateForURL:[NSURL fileURLWithPath:j->path] create:YES error:&error].path;
    j->file = [j->folder stringByAppendingPathComponent:j->path.lastPathComponent];
    Opening *o = opening;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        dispatch_sync(loading(), ^{});
        NSString *why = !o.take || j->plan.count == 0 ? @"There is nothing to export." : refusal(j, j->plan.duration);
        if (!why && !j->folder) why = reason(error, j->path);
        if (!why) why = made_ready(j, o.take);
        if (!why) why = j->e.codec == GIF ? write_animation(j, o.take) : write_movie(j, o.take);
        bool cancelled = j->stop && !why;
        if (!why && !cancelled && rename(j->file.fileSystemRepresentation, j->path.fileSystemRepresentation)) why = trouble(errno, j->path);
        // The writer keeps files of its own beside the one it was given, and drops them late.
        if (j->folder) [NSFileManager.defaultManager removeItemAtPath:j->folder error:NULL];
        if (why) lens_fail(why.UTF8String);
        j->phase = why ? FAILED : cancelled ? IDLE : DONE;
    });
    return true;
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
    NSString *file = out->phase == DONE ? job->path : job->file;
    if (!stat(file.fileSystemRepresentation, &st)) out->bytes = st.st_size;
}

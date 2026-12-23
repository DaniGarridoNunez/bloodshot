#import "movie.h"
#import "encode.h"
#import <VideoToolbox/VideoToolbox.h>

@implementation Sound {
    CMAudioFormatDescriptionRef format;
    int channels;
    int64_t next; // samples placed so far
    int64_t gone; // and how many of them the writer has
    NSMutableArray *queued; // The buffers of the rest.
}
@synthesize input;

- (instancetype)initWithChannels:(int)n {
    self = [super init];
    channels = n, queued = [NSMutableArray array];
    input = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeAudio outputSettings:@{
        AVFormatIDKey: @(kAudioFormatMPEG4AAC), AVSampleRateKey: @RATE, AVNumberOfChannelsKey: @(n), AVEncoderBitRateKey: @(128000 * n)}];
    input.expectsMediaDataInRealTime = YES;
    AudioStreamBasicDescription d = {RATE, kAudioFormatLinearPCM, kAudioFormatFlagsNativeFloatPacked, 4 * n, 1, 4 * n, n, 32, 0};
    CMAudioFormatDescriptionCreate(NULL, &d, 0, NULL, 0, NULL, NULL, &format);
    return self;
}

- (void)dealloc { CFRelease(format); }

- (double)waits { return (double)(next - gone) / RATE; }
- (double)taken { return (double)gone / RATE; }

- (bool)drain {
    while (queued.count && input.readyForMoreMediaData && !fake_during(@"busy")) {
        CMSampleBufferRef buffer = (__bridge CMSampleBufferRef)queued[0];
        if (![input appendSampleBuffer:buffer]) break;
        gone += CMSampleBufferGetNumSamples(buffer);
        [queued removeObjectAtIndex:0];
    }
    return !queued.count;
}

// Takes over `samples`, `n` interleaved frames.
- (void)write:(float *)samples count:(size_t)n {
    [self drain];
    // The next `put` makes up for it with silence.
    if (self.waits >= HOLDS) return free(samples);
    CMBlockBufferRef block;
    CMSampleBufferRef buffer;
    size_t size = n * channels * sizeof(float);
    CMBlockBufferCreateWithMemoryBlock(NULL, samples, size, kCFAllocatorMalloc, NULL, 0, size, 0, &block);
    CMAudioSampleBufferCreateReadyWithPacketDescriptions(NULL, block, format, n, CMTimeMake(next, RATE), NULL, &buffer);
    [queued addObject:CFBridgingRelease(buffer)];
    CFRelease(block);
    next += n;
    [self drain];
}

- (void)silenceTo:(int64_t)end {
    while (next < end) {
        int64_t from = next, n = MIN(end - next, RATE);
        [self write:calloc(n * channels, sizeof(float)) count:n];
        if (next == from) return;
    }
}

- (void)put:(const float *const *)planes count:(size_t)n at:(double)t {
    enum { GAP = RATE / 20 };
    int64_t start = llround(t * RATE);
    if (next == 0 || start - next > GAP) [self silenceTo:start];
    if (start - next > GAP) return;
    int64_t ahead = next - start; // of where this sound belongs
    size_t skip = ahead > GAP ? MIN((size_t)ahead, n) : 0;
    n -= skip;
    if (n < 2) return;
    // Device clocks drift, and system sound is relabelled by 16 ms a second after it starts without
    // losing a sample. Up to 0.5 percent faster or slower corrects both and cannot be heard.
    int64_t most = n / 200, less = skip ? 0 : MAX(-most, MIN(most, ahead / 64));
    size_t m = n - less;
    float *out = malloc(m * channels * sizeof(float));
    for (int c = 0; c < channels; c++) {
        const float *in = planes[c] + skip;
        for (size_t i = 0; i < m; i++) {
            double p = (double)i * (n - 1) / (m - 1);
            size_t k = MIN((size_t)p, n - 2);
            out[i * channels + c] = in[k] + (in[k + 1] - in[k]) * (float)(p - k);
        }
    }
    [self write:out count:m];
}

@end

static CMTime at(double t) { return CMTimeMakeWithSeconds(t, 60000); }

@implementation Movie {
    AVAssetWriter *writer;
    AVAssetWriterInput *video;
    AVAssetWriterInputPixelBufferAdaptor *pictures;
    NSArray<Sound *> *sounds;
    CVPixelBufferRef held;
    NSError *refused; // to open
    double frame;
}

- (instancetype)initWithFile:(NSURL *)file width:(int)w height:(int)h fps:(uint32_t)fps screen:(bool)screen sound:(NSArray<Sound *> *)sound {
    self = [super init];
    _file = file, _last = -1, frame = 1.0 / fps, sounds = sound;
    NSMutableDictionary *settings = [@{
        AVVideoCodecKey: AVVideoCodecTypeHEVC, AVVideoWidthKey: @(w), AVVideoHeightKey: @(h),
        AVVideoCompressionPropertiesKey: @{
            // Speed first: 118 instead of 64 pictures of 3456x2234 a second on an M4 Pro, so that a 60 Hz
            // recording leaves room for other programs. The higher quality makes up for what it costs.
            (id)kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality: @YES,
            AVVideoQualityKey: screen ? @0.85 : @0.75,
            AVVideoExpectedSourceFrameRateKey: @(fps),
            AVVideoMaxKeyFrameIntervalDurationKey: @1, // so the editor can jump anywhere
            AVVideoAllowFrameReorderingKey: @NO,
        }} mutableCopy];
    if (screen) settings[AVVideoColorPropertiesKey] = @{
        AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_IEC_sRGB,
        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2};
    NSError *error;
    video = picture_input(settings, &error);
    refused = error;
    if (!video) return self;
    video.expectsMediaDataInRealTime = YES;
    video.mediaTimeScale = 60000;
    pictures = [AVAssetWriterInputPixelBufferAdaptor assetWriterInputPixelBufferAdaptorWithAssetWriterInput:video sourcePixelBufferAttributes:nil];
    writer = [AVAssetWriter assetWriterWithURL:file fileType:AVFileTypeQuickTimeMovie error:&error];
    refused = error;
    writer.movieFragmentInterval = CMTimeMake(1, 1); // what is on disk plays even if Bloodshot dies
    [writer addInput:video];
    for (Sound *s in sound) [writer addInput:s.input];
    if (writer && ![writer startWriting]) refused = writer.error;
    [writer startSessionAtSourceTime:kCMTimeZero];
    return self;
}

- (void)dealloc { CVPixelBufferRelease(held); }

- (NSError *)error { return refused ?: writer.error; }

- (bool)put:(CVPixelBufferRef)picture at:(double)t {
    if (t <= _last + 0.0005) return true;
    if (!video.readyForMoreMediaData) return _dropped++, false;
    if (![pictures appendPixelBuffer:picture withPresentationTime:at(t)]) return false;
    _last = t;
    CVPixelBufferRetain(picture);
    CVPixelBufferRelease(held);
    held = picture;
    return true;
}

- (void)silenceTo:(double)t {
    for (Sound *s in sounds) [s silenceTo:llround(t * RATE)];
}

- (void)finishAt:(double)end then:(void (^)(void))done {
    if (held && end - _last > 1.5 * frame) [self put:held at:end - frame];
    [self silenceTo:end];
    if (writer.status != AVAssetWriterStatusWriting) return done();
    [video markAsFinished]; // or the sound waits for more of it
    for (double until = host_now() + HOLDS; writer.status == AVAssetWriterStatusWriting && host_now() < until; usleep(2000)) {
        bool waits = false;
        for (Sound *s in sounds) waits |= ![s drain];
        if (!waits) break;
    }
    if (writer.status != AVAssetWriterStatusWriting) return done();
    [writer endSessionAtSourceTime:at(end)];
    [writer finishWritingWithCompletionHandler:done];
}

- (void)cancel { [writer cancelWriting]; }

@end

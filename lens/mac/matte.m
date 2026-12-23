// Where the person is in the camera picture, and that person before a blurred room or none at all. The
// masks are made once for the whole camera film and kept beside the take as `mask.mov`, a film of light on
// dark with the same pictures at the same times.
#import "compose.h"
#import "encode.h"
#import "person.h"
#import <Accelerate/Accelerate.h>
#import <CoreML/CoreML.h>
#import <MetalPerformanceShaders/MetalPerformanceShaders.h>
#import <Vision/Vision.h>
#include <sys/stat.h>

static const char shader[] = {
#embed "compose_types.h"
    ,
#embed "matte.metal"
    , 0
};

static id<MTLComputePipelineState> kernel(NSString *name) {
    static NSMutableDictionary<NSString *, id<MTLComputePipelineState>> *made;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSError *e;
        id<MTLLibrary> library = [gpu() newLibraryWithSource:@(shader) options:nil error:&e];
        if (!library) NSLog(@"lens: %@", e);
        made = [NSMutableDictionary dictionary];
        for (NSString *n in library.functionNames) made[n] = [gpu() newComputePipelineStateWithFunction:[library newFunctionWithName:n] error:NULL];
    });
    return made[name];
}

static id<MTLTexture> sheet(MTLPixelFormat format, NSUInteger w, NSUInteger h) {
    MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:format width:w height:h mipmapped:NO];
    d.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite;
    d.storageMode = MTLStorageModePrivate;
    return [gpu() newTextureWithDescriptor:d];
}

// Runs a kernel over all of the texture `all`.
static void run(id<MTLCommandBuffer> work, NSString *name, NSArray<id<MTLTexture>> *textures, id<MTLTexture> all, const Cut_out *c) {
    id<MTLComputeCommandEncoder> e = [work computeCommandEncoder];
    [e setComputePipelineState:kernel(name)];
    for (NSUInteger i = 0; i < textures.count; i++) [e setTexture:textures[i] atIndex:i];
    [e setBytes:c length:sizeof *c atIndex:0];
    [e dispatchThreads:MTLSizeMake(all.width, all.height, 1) threadsPerThreadgroup:MTLSizeMake(16, 16, 1)];
    [e endEncoding];
}

// How the luma of `mask` reads. Decoders hand it over in either range.
static simd_float2 level(Still *mask) {
    simd_float4x4 m = mask->source.to_rgb;
    return simd_make_float2(m.columns[0].x, m.columns[3].x + (m.columns[1].x + m.columns[2].x) * 128 / 255);
}

// Finding the person.

enum { ROUGH_W = 512, ROUGH_H = 384 }; // What Vision answers with at this quality.

static VNGeneratePersonSegmentationRequest *request(void) {
    VNGeneratePersonSegmentationRequest *r = [VNGeneratePersonSegmentationRequest new];
    r.qualityLevel = VNGeneratePersonSegmentationRequestQualityLevelBalanced;
    r.outputPixelFormat = kCVPixelFormatType_OneComponent8;
    // The neural engine can hang for half a minute and then fail. The GPU does this in 19 ms.
    NSDictionary<VNComputeStage, NSArray<id<MLComputeDeviceProtocol>> *> *stages = [r supportedComputeStageDevicesAndReturnError:NULL];
    for (VNComputeStage stage in stages) {
        id<MLComputeDeviceProtocol> best = nil;
        for (id<MLComputeDeviceProtocol> d in stages[stage]) {
            if ([(id)d isKindOfClass:MLGPUComputeDevice.class] || (!best && [(id)d isKindOfClass:MLCPUComputeDevice.class])) best = d;
        }
        [r setComputeDevice:best forComputeStage:stage];
    }
    return r;
}

// Makes masks, one picture at a time. Belongs to one queue.
@interface Eye : NSObject
@end
@implementation Eye {
    VNGeneratePersonSegmentationRequest *find;
    VNSequenceRequestHandler *film;
    id<MTLCommandQueue> queue;
    MPSImageGuidedFilter *filter;
    CVPixelBufferPoolRef pool;
    id<MTLTexture> rough, picture, mask, lines, fine, whole;
}

- (instancetype)initWithSize:(simd_float2)size {
    self = [super init];
    find = request();
    film = [VNSequenceRequestHandler new];
    queue = [gpu() newCommandQueue];
    // Wide enough to reach from a rough edge to the true one, and a floor under which contrast is noise.
    filter = [[MPSImageGuidedFilter alloc] initWithDevice:gpu() kernelDiameter:13];
    filter.epsilon = 0.0008;
    NSUInteger w = 480, h = lroundf(480 * size.y / size.x);
    MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatR8Unorm width:ROUGH_W height:ROUGH_H mipmapped:NO];
    rough = [gpu() newTextureWithDescriptor:d];
    picture = sheet(MTLPixelFormatRGBA16Float, w, h);
    mask = sheet(MTLPixelFormatR16Float, w, h);
    lines = sheet(MTLPixelFormatRGBA16Float, w, h);
    whole = sheet(MTLPixelFormatRGBA8Unorm, size.x, size.y);
    fine = sheet(MTLPixelFormatR16Float, size.x, size.y);
    CVPixelBufferPoolCreate(NULL, NULL, (__bridge CFDictionaryRef)@{
        (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange), (id)kCVPixelBufferWidthKey: @(size.x), (id)kCVPixelBufferHeightKey: @(size.y),
        (id)kCVPixelBufferIOSurfacePropertiesKey: @{}, (id)kCVPixelBufferMetalCompatibilityKey: @YES }, &pool);
    return self;
}

- (void)dealloc { CVPixelBufferPoolRelease(pool); }

// The person in `p` as Vision sees them, in 512 by 384 bytes. Nil when it cannot look.
- (NSMutableData *)look:(Still *)p error:(NSError **)error {
    NSMutableData *out = [NSMutableData dataWithLength:ROUGH_W * ROUGH_H];
    // A drawing is no person to Vision, so the drawn one says where they are, about as well as Vision would.
    if (fake_devices && outline_person(p->buffer, out.mutableBytes, ROUGH_W, ROUGH_H, 14, 4)) return out;
    if (![film performRequests:@[ find ] onCVPixelBuffer:p->buffer error:error]) return nil;
    CVPixelBufferRef found = find.results.firstObject.pixelBuffer;
    CVPixelBufferLockBaseAddress(found, kCVPixelBufferLock_ReadOnly);
    vImage_Buffer from = { CVPixelBufferGetBaseAddress(found), CVPixelBufferGetHeight(found), CVPixelBufferGetWidth(found), CVPixelBufferGetBytesPerRow(found) };
    vImage_Buffer to = { out.mutableBytes, ROUGH_H, ROUGH_W, ROUGH_W };
    vImageScale_Planar8(&from, &to, NULL, kvImageNoFlags);
    CVPixelBufferUnlockBaseAddress(found, kCVPixelBufferLock_ReadOnly);
    return out;
}

// The mask of `p` from a rough one, its edges moved onto those of the picture. `before` is the mask of the
// picture before, or nil.
- (Still *)refine:(Still *)p from:(NSData *)found after:(Still *)before {
    [rough replaceRegion:MTLRegionMake2D(0, 0, ROUGH_W, ROUGH_H) mipmapLevel:0 withBytes:found.bytes bytesPerRow:ROUGH_W];
    CVPixelBufferRef b;
    CVPixelBufferPoolCreatePixelBuffer(NULL, pool, &b);
    id<MTLTexture> luma = plane_texture(b, 0, MTLPixelFormatR8Unorm), chroma = plane_texture(b, 1, MTLPixelFormatRG8Unorm);
    id<MTLCommandBuffer> work = [queue commandBuffer];
    Cut_out c = { .camera = p->source, .flag = before != nil };
    if (before) c.level = level(before);
    run(work, @"lesson", @[ p->plane[0], p->plane[1], rough, picture, mask ], picture, &c);
    run(work, @"whole", @[ p->plane[0], p->plane[1], whole ], whole, &c);
    [filter encodeRegressionToCommandBuffer:work sourceTexture:mask guidanceTexture:picture weightsTexture:nil destinationCoefficientsTexture:lines];
    [filter encodeReconstructionToCommandBuffer:work guidanceTexture:whole coefficientsTexture:lines destinationTexture:fine];
    run(work, @"settle", @[ fine, rough, before ? before->plane[0] : rough, luma, chroma ], luma, &c);
    [work commit];
    [work waitUntilCompleted];
    Still *made = [[Still alloc] initWithBuffer:b at:p->at];
    CVPixelBufferRelease(b);
    return made;
}

@end

// Making the film of masks.

@interface Matte ()
@property (atomic) Film *film;
@end

@implementation Matte {
    NSString *file;
    dispatch_once_t begun;
    dispatch_group_t work;
    _Atomic uint32_t phase;
    _Atomic float progress;
    // Single masks for whoever cannot wait for the film.
    dispatch_queue_t quick;
    Eye *eye;                            // On `quick`.
    NSMutableDictionary<NSNumber *, Still *> *ready;
    NSArray<Still *> *wanted;
}

- (instancetype)initWithCamera:(Film *)film folder:(NSString *)folder {
    self = [super init];
    camera = film;
    file = [folder stringByAppendingPathComponent:@"mask.mov"];
    work = dispatch_group_create();
    quick = dispatch_queue_create("bloodshot.mask", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0));
    ready = [NSMutableDictionary dictionary];
    [self load];
    return self;
}

- (bool)load {
    if (![NSFileManager.defaultManager fileExistsAtPath:file]) return false;
    Film *f = [[Film alloc] initWithAsset:[AVURLAsset assetWithURL:[NSURL fileURLWithPath:file]]];
    // One mask for each picture, or they would go to the wrong ones.
    if (!f || f->count != camera->count) return false;
    // Compiled here rather than at the first picture, on the main thread.
    kernel(@"person");
    self.film = f;
    phase = DONE;
    return true;
}

- (void)make {
    if (self.film) return;
    dispatch_once(&begun, ^{
        phase = WORKING;
        // Nobody else holds the matte while it is made, so closing the take ends the work.
        __weak Matte *weak = self;
        Film *film = camera;
        NSString *to = file;
        dispatch_group_t group = work;
        dispatch_group_async(group, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ [Matte film:film into:to for:weak]; });
    });
}

- (void)wait:(_Atomic bool *)stop {
    while (dispatch_group_wait(work, dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_MSEC)) && !*stop) {}
}

- (Job)job {
    struct stat st;
    return (Job) { .bytes = phase == DONE && !stat(file.fileSystemRepresentation, &st) ? st.st_size : 0, .phase = phase, .progress = phase == DONE ? 1 : progress };
}

- (void)over:(NSError *)error {
    if (!error && [self load]) return;
    lens_fail([NSString stringWithFormat:@"The background of the camera could not be found. %@", error.localizedDescription ?: @""].UTF8String);
    phase = FAILED;
}

// The value between the other two, for each byte. What only one picture shows is a flicker.
static NSMutableData *middle(NSData *a, NSData *b, NSData *c) {
    NSMutableData *out = [NSMutableData dataWithLength:b.length];
    const uint8_t *x = a.bytes, *y = b.bytes, *z = c.bytes;
    uint8_t *o = out.mutableBytes;
    for (size_t i = 0; i < b.length; i++) o[i] = MAX(MIN(x[i], y[i]), MIN(MAX(x[i], y[i]), z[i]));
    return out;
}

+ (void)film:(Film *)film into:(NSString *)file for:(__weak Matte *)weak {
    NSError *error;
    NSURL *room = [NSFileManager.defaultManager URLForDirectory:NSItemReplacementDirectory inDomain:NSUserDomainMask appropriateForURL:[NSURL fileURLWithPath:file] create:YES error:&error];
    NSURL *made = [room URLByAppendingPathComponent:@"mask.mov"];
    AVAssetWriter *writer = room ? [AVAssetWriter assetWriterWithURL:made fileType:AVFileTypeQuickTimeMovie error:&error] : nil;
    if (!writer) return [weak over:error];
    AVAssetWriterInput *input = picture_input(@{
        AVVideoCodecKey: AVVideoCodecTypeHEVC, AVVideoWidthKey: @(film->size.x), AVVideoHeightKey: @(film->size.y),
        AVVideoColorPropertiesKey: @{ AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2 },
        AVVideoCompressionPropertiesKey: @{ AVVideoQualityKey: @0.75, AVVideoMaxKeyFrameIntervalDurationKey: @1, AVVideoAllowFrameReorderingKey: @NO, (id)kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality: @YES } }, &error);
    if (!input) {
        [NSFileManager.defaultManager removeItemAtURL:room error:NULL];
        return [weak over:error];
    }
    AVAssetWriterInputPixelBufferAdaptor *adaptor = [AVAssetWriterInputPixelBufferAdaptor assetWriterInputPixelBufferAdaptorWithAssetWriterInput:input sourcePixelBufferAttributes:nil];
    [writer addInput:input];
    [writer startWriting];
    [writer startSessionAtSourceTime:kCMTimeZero];

    Eye *eye = [[Eye alloc] initWithSize:film->size];
    Lane *lane = [[Lane alloc] initWithFilm:film];
    Still *now = nil, *mask = nil;
    NSData *before = nil, *found = nil;
    // One picture ahead, for the one after each.
    for (uint32_t i = 0; i <= film->count; i++) @autoreleasepool {
        Matte *m = weak;
        if (!m || error || writer.status != AVAssetWriterStatusWriting) break;
        // Whoever looks at a picture right now goes first.
        dispatch_sync(m->quick, ^{});
        Still *next = now;
        NSData *seen = found;
        if (i < film->count) {
            uint32_t list[4], n = 0;
            for (uint32_t k = i; k < film->count && n < 4; k++) list[n++] = k;
            [lane want:list count:n];
            // A damaged picture shows as the one before it, and so does its mask.
            next = [lane wait:i] ?: now;
            if (next && !(seen = next == now ? found : [eye look:next error:&error])) break;
        }
        if (i > 0) {
            if (now) mask = [eye refine:now from:middle(before ?: found, found, seen ?: found) after:mask];
            while (!input.readyForMoreMediaData && writer.status == AVAssetWriterStatusWriting) usleep(500);
            if (mask) [adaptor appendPixelBuffer:mask->buffer withPresentationTime:CMTimeMakeWithSeconds(film->samples[film->order[i - 1]].pts, 90000)];
            m->progress = (float)i / film->count;
        }
        before = found, found = seen, now = next;
    }
    [lane stop];
    [input markAsFinished];
    if (!weak || error) [writer cancelWriting];
    else {
        dispatch_semaphore_t closed = dispatch_semaphore_create(0);
        [writer finishWritingWithCompletionHandler:^{ dispatch_semaphore_signal(closed); }];
        dispatch_semaphore_wait(closed, DISPATCH_TIME_FOREVER);
        error = writer.error;
        if (!error && rename(made.path.fileSystemRepresentation, file.fileSystemRepresentation)) error = [NSError errorWithDomain:NSPOSIXErrorDomain code:errno userInfo:nil];
    }
    [NSFileManager.defaultManager removeItemAtURL:room error:NULL];
    [weak over:error];
}

// Single masks.

// On `quick`.
- (Still *)cut:(Still *)p {
    if (!eye) eye = [[Eye alloc] initWithSize:camera->size];
    @autoreleasepool {
        NSError *error;
        NSData *found = [eye look:p error:&error];
        return found ? [eye refine:p from:found after:nil] : nil;
    }
}

- (Still *)maskNow:(Still *)p {
    __block Still *made;
    dispatch_sync(quick, ^{ made = [self cut:p]; });
    return made;
}

- (void)want:(NSArray<Still *> *)pictures {
    @synchronized (ready) {
        wanted = pictures;
        NSMutableSet *keep = [NSMutableSet set];
        for (Still *p in pictures) [keep addObject:@(p->at)];
        for (NSNumber *at in ready.allKeys) if (![keep containsObject:at]) [ready removeObjectForKey:at];
        for (Still *p in pictures) {
            if (ready[@(p->at)]) continue;
            dispatch_async(quick, ^{
                @synchronized (self->ready) {
                    if (self->ready[@(p->at)] || ![self->wanted containsObject:p]) return;
                }
                Still *made = [self cut:p];
                @synchronized (self->ready) { if (made) self->ready[@(p->at)] = made; }
            });
        }
    }
}

- (Still *)look:(uint32_t)at {
    @synchronized (ready) { return ready[@(at)]; }
}

@end

@implementation Masks {
    Matte *matte;
    Lane *lane;
}

- (instancetype)initWithMatte:(Matte *)m {
    self = [super init];
    matte = m;
    return self;
}

- (void)want:(const uint32_t *)list count:(uint32_t)n from:(Lane *)pictures {
    if (!lane && matte.film) lane = [[Lane alloc] initWithFilm:matte.film];
    if (lane) return [lane want:list count:n];
    NSMutableArray *near = [NSMutableArray array];
    for (uint32_t i = 0; i < n; i++) {
        Still *p = [pictures look:list[i]];
        if (p) [near addObject:p];
    }
    [matte want:near];
}

- (bool)put:(Still *)picture {
    if (!picture->mask) picture->mask = lane ? [lane look:picture->at] : [matte look:picture->at];
    return picture->mask || matte.job.phase == FAILED;
}

- (void)wait:(Still *)picture {
    // One that cannot be read from the film is made again.
    if (!picture->mask) picture->mask = [lane wait:picture->at] ?: [matte maskNow:picture];
}

- (void)stop { [lane stop]; }

@end

// Using a mask.

@implementation Cutter {
    Still *from, *made;
    uint32_t how;
    id<MTLTexture> room, blurred;
}

- (Still *)cut:(Still *)camera how:(uint32_t)back on:(id<MTLCommandBuffer>)work {
    if (camera == from && back == how) return made;
    simd_float2 size = camera->source.size;
    if (!made || made->source.size.x != size.x || made->source.size.y != size.y) {
        made = [[Still alloc] initWithTexture:sheet(MTLPixelFormatRGBA16Float, size.x, size.y)];
        room = sheet(MTLPixelFormatRGBA16Float, size.x / 4, size.y / 4);
        blurred = sheet(MTLPixelFormatRGBA16Float, size.x / 4, size.y / 4);
    }
    from = camera;
    how = back;
    Still *mask = camera->mask;
    Cut_out c = { .camera = camera->source, .level = level(mask), .flag = back == CAM_REMOVE };
    if (back == CAM_BLUR) {
        run(work, @"behind", @[ camera->plane[0], camera->plane[1], mask->plane[0], room ], room, &c);
        run(work, @"bokeh", @[ room, blurred ], blurred, &c);
    }
    run(work, @"person", @[ camera->plane[0], camera->plane[1], mask->plane[0], blurred, made->plane[0] ], made->plane[0], &c);
    [work addCompletedHandler:^(id<MTLCommandBuffer> done) { (void)camera; (void)mask; }];
    return made;
}

@end

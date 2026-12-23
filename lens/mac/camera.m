// The camera: one session feeds the live bubble and the recording.
#import "capture.h"
#import <Metal/Metal.h>
#import <os/lock.h>

static NSString *const shader = @"\
#include <metal_stdlib>\n\
using namespace metal;\n\
struct Look { float2 size, span; float radius; uint squircle, mirror, hd; };\n\
vertex float4 corners(uint i [[vertex_id]]) { return float4(i == 1 ? 3 : -1, i == 2 ? 3 : -1, 0, 1); }\n\
// Distance in pixels to the edge of the shape, negative inside.\n\
static float edge(float2 p, constant Look &k) {\n\
    float2 half_size = k.size / 2;\n\
    float limit = min(half_size.x, half_size.y), r = min(k.radius, limit);\n\
    float reach = r, n = 2;\n\
    if (k.squircle && r > 0) {\n\
        // A continuous corner starts 1.528 radii away. The exponent keeps its middle where the arc's is.\n\
        reach = min(1.528665 * r, limit);\n\
        n = -1 / log2(1 - 0.292893 * r / reach);\n\
    }\n\
    float2 q = abs(p - half_size) - (half_size - reach);\n\
    if (q.x <= 0 || q.y <= 0) return max(q.x, q.y) - reach;\n\
    float2 u = q / reach;\n\
    float norm = pow(pow(u.x, n) + pow(u.y, n), 1 / n);\n\
    float slope = length(pow(u / norm, n - 1));\n\
    return (norm - 1) * reach / slope;\n\
}\n\
fragment float4 bubble(float4 at [[position]], constant Look &k [[buffer(0)]],\n\
                       texture2d<float> luma [[texture(0)]], texture2d<float> chroma [[texture(1)]]) {\n\
    constexpr sampler s(filter::linear, address::clamp_to_edge);\n\
    float2 uv = at.xy / k.size;\n\
    if (k.mirror) uv.x = 1 - uv.x;\n\
    uv = 0.5 + (uv - 0.5) * k.span;\n\
    // Shrinking takes as many bilinear taps as it needs to touch every source pixel.\n\
    float2 step = k.span / k.size;\n\
    int taps = clamp(int(ceil(step.x * luma.get_width() / 2)), 1, 6);\n\
    float3 c = 0;\n\
    for (int y = 0; y < taps; y++) for (int x = 0; x < taps; x++) {\n\
        float2 p = uv + ((float2(x, y) + 0.5) / taps - 0.5) * step;\n\
        c += float3(luma.sample(s, p).r, chroma.sample(s, p).rg);\n\
    }\n\
    c = (c / (taps * taps) - float3(16, 128, 128) / 255) * float3(255.0 / 219, 255.0 / 224, 255.0 / 224);\n\
    float2 rv_bu = k.hd ? float2(1.5748, 1.8556) : float2(1.402, 1.772);\n\
    float2 g = k.hd ? float2(0.1873, 0.4681) : float2(0.3441, 0.7141);\n\
    float3 rgb = saturate(float3(c.x + rv_bu.x * c.z, c.x - g.x * c.y - g.y * c.z, c.x + rv_bu.y * c.y));\n\
    float alpha = saturate(0.5 - edge(at.xy, k));\n\
    return float4(rgb * alpha, alpha);\n\
}\n";

typedef struct { simd_float2 size, span; float radius; uint32_t squircle, mirror, hd; } Look;

@interface Camera : NSObject <AVCaptureVideoDataOutputSampleBufferDelegate>
@end

@implementation Camera {
@public
    NSString *name;
    _Atomic bool dead; // failed to open, or unplugged
    _Atomic double last; // when a picture came, by the host clock. It starts as the time of opening
    _Atomic bool live;
@private
    dispatch_queue_t queue; // owns everything down to `lock`
    AVCaptureSession *session;
    dispatch_source_t timer;
    CVPixelBufferRef newest;
    id<MTLCommandQueue> gpu;
    id<MTLRenderPipelineState> pipeline;
    CVMetalTextureCacheRef textures;
    CVPixelBufferPoolRef pool;
    uint32_t pool_w, pool_h;

    os_unfair_lock lock;
    Bubble want;
    CVPixelBufferRef ready, given[2];
}

- (instancetype)initWithName:(NSString *)id {
    self = [super init];
    name = id;
    last = host_now();
    lock = OS_UNFAIR_LOCK_INIT;
    queue = dispatch_queue_create("lens.camera", dispatch_queue_attr_make_with_qos_class(
        DISPATCH_QUEUE_SERIAL_WITH_AUTORELEASE_POOL, QOS_CLASS_USER_INTERACTIVE, 0));
    dispatch_async(queue, ^{
        [self prepareGPU];
        if (fake_devices && [id isEqual:@"fake:camera"]) [self openFake];
        else [self openReal];
    });
    return self;
}

- (void)dealloc {
    CVPixelBufferRelease(newest);
    CVPixelBufferRelease(ready);
    CVPixelBufferRelease(given[0]);
    CVPixelBufferRelease(given[1]);
    CVPixelBufferPoolRelease(pool);
    if (textures) CFRelease(textures);
}

- (void)close {
    dispatch_async(queue, ^{
        [self->session stopRunning];
        if (self->timer) dispatch_source_cancel(self->timer);
    });
}

// Sources

// The largest format up to 1080p that reaches 30 frames a second, at its best rate up to 60.
static AVCaptureDeviceFormat *best_format(AVCaptureDevice *d, CMTime *frame) {
    AVCaptureDeviceFormat *best = nil;
    double score = 0;
    for (AVCaptureDeviceFormat *f in d.formats) {
        CMVideoDimensions size = CMVideoFormatDescriptionGetDimensions(f.formatDescription);
        if (size.width > 1920 || size.height > 1080) continue;
        for (AVFrameRateRange *r in f.videoSupportedFrameRateRanges) {
            if (r.maxFrameRate < 29.9 || r.minFrameRate > 60) continue;
            double s = (double)size.width * size.height * 1000 + MIN(r.maxFrameRate, 60);
            if (s <= score) continue;
            score = s, best = f;
            *frame = r.maxFrameRate > 60.1 ? CMTimeMake(1, 60) : r.minFrameDuration;
        }
    }
    return best;
}

- (void)broke:(NSNotification *)n { dead = true; }

- (uint32_t)state {
    if (dead || host_now() - last > (live ? STALLED : PATIENCE)) return DEAD;
    return live ? LIVE : OPENING;
}

- (void)openReal {
    // Opening an input without permission would bring up the prompt. Only `lens_ask` does that.
    bool may = [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeVideo] == AVAuthorizationStatusAuthorized;
    AVCaptureDevice *device = may ? [AVCaptureDevice deviceWithUniqueID:name] : nil;
    AVCaptureDeviceInput *input = device ? [AVCaptureDeviceInput deviceInputWithDevice:device error:nil] : nil;
    if (!input) return [self broke:nil];
    AVCaptureVideoDataOutput *output = AVCaptureVideoDataOutput.new;
    output.videoSettings = @{(NSString *)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange),
                             (NSString *)kCVPixelBufferMetalCompatibilityKey: @YES};
    [output setSampleBufferDelegate:self queue:queue];
    session = AVCaptureSession.new;
    [session beginConfiguration];
    [session addInput:input];
    [session addOutput:output];
    [session commitConfiguration];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(broke:) name:AVCaptureSessionRuntimeErrorNotification object:session];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(broke:) name:AVCaptureDeviceWasDisconnectedNotification object:device];
    CMTime frame;
    AVCaptureDeviceFormat *format = best_format(device, &frame);
    // The session picks its own format as it starts, unless the device is locked meanwhile.
    bool locked = format && [device lockForConfiguration:nil];
    if (locked) {
        device.activeFormat = format;
        device.activeVideoMinFrameDuration = frame;
    }
    [session startRunning];
    if (locked) [device unlockForConfiguration];
}

- (void)captureOutput:(AVCaptureOutput *)output didOutputSampleBuffer:(CMSampleBufferRef)b fromConnection:(AVCaptureConnection *)c {
    CMTime at = CMSyncConvertTime(CMSampleBufferGetPresentationTimeStamp(b), session.synchronizationClock, CMClockGetHostTimeClock());
    [self picture:CMSampleBufferGetImageBuffer(b) at:CMTimeGetSeconds(at)];
}

// Moving colour bars, and a white disc that crosses the picture once in each second of the host clock.
- (void)openFake {
    if (fake(@"fail")) return [self broke:nil];
    enum { W = 1920, H = 1080, FPS = 30, R = 90 };
    CVPixelBufferPoolRef frames;
    CVPixelBufferPoolCreate(NULL, NULL, (__bridge CFDictionaryRef)@{
        (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange),
        (id)kCVPixelBufferWidthKey: @(W), (id)kCVPixelBufferHeightKey: @(H),
        (id)kCVPixelBufferIOSurfacePropertiesKey: @{}, (id)kCVPixelBufferMetalCompatibilityKey: @YES}, &frames);
    // One row of 75 percent bars, twice as wide as the picture.
    static const uint8_t bars[8][3] = {{180, 128, 128}, {168, 44, 136}, {145, 147, 44}, {133, 63, 52},
                                       {63, 193, 204}, {51, 109, 212}, {28, 212, 120}, {16, 128, 128}};
    NSMutableData *lumas = [NSMutableData dataWithLength:2 * W], *chromas = [NSMutableData dataWithLength:2 * W];
    uint8_t *luma = lumas.mutableBytes, *chroma = chromas.mutableBytes;
    for (int x = 0; x < 2 * W; x++) {
        const uint8_t *bar = bars[x % W * 8 / W];
        luma[x] = bar[0];
        chroma[x] = bar[1 + x % 2];
    }
    __block int64_t frame = (int64_t)(host_now() * FPS) + 1;
    timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, DISPATCH_TIMER_STRICT, queue);
    dispatch_source_set_timer(timer, dispatch_time(0, (int64_t)(((double)frame / FPS - host_now()) * 1e9)), NSEC_PER_SEC / FPS, 0);
    dispatch_source_set_cancel_handler(timer, ^{ CVPixelBufferPoolRelease(frames); });
    dispatch_source_set_event_handler(timer, ^{
        if (fake_during(@"unplug")) return;
        while ((double)(frame + 1) / FPS <= host_now()) frame++;
        CVPixelBufferRef p;
        CVPixelBufferPoolCreatePixelBuffer(NULL, frames, &p);
        CVPixelBufferLockBaseAddress(p, 0);
        int shift = (int)(frame * 2 % W);
        double centre = (double)(frame % FPS) / FPS * W;
        for (int plane = 0; plane < 2; plane++) {
            const uint8_t *from = (const uint8_t *)(plane ? chromas : lumas).bytes + shift;
            for (int y = 0; y < H >> plane; y++) {
                uint8_t *row = (uint8_t *)CVPixelBufferGetBaseAddressOfPlane(p, plane) + y * CVPixelBufferGetBytesPerRowOfPlane(p, plane);
                memcpy(row, from, W);
                double dy = (y << plane) - H / 2, half = R * R - dy * dy;
                int a = MAX(0, (int)(centre - sqrt(MAX(half, 0)))) & ~1, b = MIN(W, (int)(centre + sqrt(MAX(half, 0)))) & ~1;
                if (b > a) memset(row + a, plane ? 128 : 235, b - a);
            }
        }
        CVPixelBufferUnlockBaseAddress(p, 0);
        CVBufferSetAttachment(p, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, kCVAttachmentMode_ShouldPropagate);
        CVBufferSetAttachment(p, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, kCVAttachmentMode_ShouldPropagate);
        CVBufferSetAttachment(p, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, kCVAttachmentMode_ShouldPropagate);
        [self picture:p at:(double)frame / FPS];
        CVPixelBufferRelease(p);
        frame++;
    });
    dispatch_activate(timer);
}

- (void)picture:(CVPixelBufferRef)p at:(double)at {
    last = host_now(), live = true;
    rec_camera(p, at);
    CVPixelBufferRetain(p);
    CVPixelBufferRelease(newest);
    newest = p;
    [self draw];
}

// The bubble

- (void)prepareGPU {
    id<MTLDevice> device = MTLCreateSystemDefaultDevice();
    gpu = [device newCommandQueue];
    id<MTLLibrary> library = [device newLibraryWithSource:shader options:nil error:nil];
    MTLRenderPipelineDescriptor *d = MTLRenderPipelineDescriptor.new;
    d.vertexFunction = [library newFunctionWithName:@"corners"];
    d.fragmentFunction = [library newFunctionWithName:@"bubble"];
    d.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
    pipeline = [device newRenderPipelineStateWithDescriptor:d error:nil];
    CVMetalTextureCacheCreate(NULL, NULL, device, NULL, &textures);
}

- (CVMetalTextureRef)textureOf:(CVPixelBufferRef)p plane:(size_t)plane format:(MTLPixelFormat)format CF_RETURNS_RETAINED {
    CVMetalTextureRef t = NULL;
    size_t w = CVPixelBufferIsPlanar(p) ? CVPixelBufferGetWidthOfPlane(p, plane) : CVPixelBufferGetWidth(p);
    size_t h = CVPixelBufferIsPlanar(p) ? CVPixelBufferGetHeightOfPlane(p, plane) : CVPixelBufferGetHeight(p);
    CVMetalTextureCacheCreateTextureFromImage(NULL, textures, p, NULL, format, w, h, plane, &t);
    return t;
}

- (void)draw {
    os_unfair_lock_lock(&lock);
    Bubble b = want;
    os_unfair_lock_unlock(&lock);
    if (!b.w || !b.h || !newest) return; // nobody shows the bubble
    if (b.w != pool_w || b.h != pool_h) {
        CVPixelBufferPoolRelease(pool);
        CVPixelBufferPoolCreate(NULL, NULL, (__bridge CFDictionaryRef)@{
            (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA),
            (id)kCVPixelBufferWidthKey: @(b.w), (id)kCVPixelBufferHeightKey: @(b.h),
            (id)kCVPixelBufferIOSurfacePropertiesKey: @{}, (id)kCVPixelBufferMetalCompatibilityKey: @YES}, &pool);
        pool_w = b.w, pool_h = b.h;
    }
    CVPixelBufferRef out;
    CVPixelBufferPoolCreatePixelBuffer(NULL, pool, &out);
    double w = CVPixelBufferGetWidth(newest), h = CVPixelBufferGetHeight(newest);
    double fill = MAX(b.w / w, b.h / h) * b.crop; // output pixels per camera pixel
    CFStringRef matrix = CVBufferCopyAttachment(newest, kCVImageBufferYCbCrMatrixKey, NULL);
    Look look = {.size = {b.w, b.h}, .span = {b.w / (w * fill), b.h / (h * fill)}, .radius = b.radius, .squircle = b.squircle,
                 .mirror = b.mirror, .hd = !matrix || !CFEqual(matrix, kCVImageBufferYCbCrMatrix_ITU_R_601_4)};
    if (matrix) CFRelease(matrix);
    CVMetalTextureRef luma = [self textureOf:newest plane:0 format:MTLPixelFormatR8Unorm];
    CVMetalTextureRef chroma = [self textureOf:newest plane:1 format:MTLPixelFormatRG8Unorm];
    CVMetalTextureRef target = [self textureOf:out plane:0 format:MTLPixelFormatBGRA8Unorm];

    MTLRenderPassDescriptor *pass = MTLRenderPassDescriptor.new;
    pass.colorAttachments[0].texture = CVMetalTextureGetTexture(target);
    pass.colorAttachments[0].loadAction = MTLLoadActionDontCare;
    pass.colorAttachments[0].storeAction = MTLStoreActionStore;
    id<MTLCommandBuffer> work = [gpu commandBuffer];
    id<MTLRenderCommandEncoder> e = [work renderCommandEncoderWithDescriptor:pass];
    [e setRenderPipelineState:pipeline];
    [e setFragmentBytes:&look length:sizeof look atIndex:0];
    [e setFragmentTexture:CVMetalTextureGetTexture(luma) atIndex:0];
    [e setFragmentTexture:CVMetalTextureGetTexture(chroma) atIndex:1];
    [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [e endEncoding];
    [work addCompletedHandler:^(id<MTLCommandBuffer> done) {
        CFRelease(luma);
        CFRelease(chroma);
        CFRelease(target);
        os_unfair_lock_lock(&self->lock);
        CVPixelBufferRef old = self->ready;
        self->ready = out;
        os_unfair_lock_unlock(&self->lock);
        CVPixelBufferRelease(old);
    }];
    [work commit];
}

- (CVPixelBufferRef)frame:(const Bubble *)b {
    os_unfair_lock_lock(&lock);
    bool changed = memcmp(&want, b, sizeof want) != 0;
    want = *b;
    CVPixelBufferRef out = ready, old = NULL;
    ready = NULL;
    if (out) old = given[1], given[1] = given[0], given[0] = out;
    os_unfair_lock_unlock(&lock);
    CVPixelBufferRelease(old);
    if (changed) dispatch_async(queue, ^{ [self draw]; });
    return out;
}

@end

static Camera *camera;

void lens_cam_open(Bytes id, size_t n) {
    NSString *name = text(id, n);
    if (camera && camera_state() != DEAD && [camera->name isEqual:name]) return;
    [camera close];
    camera = [[Camera alloc] initWithName:name];
}

void lens_cam_close(void) {
    [camera close];
    camera = nil;
}

uint32_t camera_state(void) { return camera ? camera.state : CLOSED; }

uint64_t lens_cam_frame(const Bubble *b) { return (uintptr_t)[camera frame:b]; }

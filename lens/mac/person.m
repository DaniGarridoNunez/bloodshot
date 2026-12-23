// The stand-in for a camera: a drawn person who breathes, looks around, blinks and talks.
#import "capture.h"
#import <Metal/Metal.h>
#import <simd/simd.h>

static const char shader[] = {
#embed "person.metal"
    , 0
};

typedef struct {
    float breath, turn, nod, tilt, blink, open, wide, lean;
    uint32_t clock;
} Mood;

static double ease(double lo, double hi, double x) {
    x = fmax(0, fmin(1, (x - lo) / (hi - lo)));
    return x * x * (3 - 2 * x);
}

// Everything comes from the bits of `frame` that the clock shows, so a picture can be made again.
static Mood mood(int64_t frame) {
    frame &= 0xffff;
    double t = (double)frame / PERSON_FPS;
    double phrase = fmod(t, 5.2), said = ease(0.2, 0.45, phrase) * (1 - ease(3.7, 4.1, phrase));
    // Syllables come about five times a second and never quite evenly.
    double beat = sin(2 * M_PI * (2.45 * t + 0.35 * sin(1.7 * t)));
    // Twice a minute they lean over for five seconds, once to each side.
    double minute = fmod(t, 60);
    double lean = ease(44, 45.4, minute) * (1 - ease(50, 51.4, minute)) - ease(20, 21.4, minute) * (1 - ease(26, 27.4, minute));
    double blink = fmin(fabs(fmod(t, 3.7) - 1.1), fabs(fmod(t, 6.1) - 4.3));
    return (Mood){
        .breath = sin(2 * M_PI * t / 4.1),
        .turn = 0.62 * sin(0.53 * t) + 0.38 * sin(1.27 * t + 1),
        .nod = 0.5 * sin(0.9 * t + 2) + 0.5 * said * sin(2.6 * t),
        .tilt = 0.028 * sin(0.61 * t + 0.6) + 0.012 * sin(1.9 * t),
        .blink = 1 - ease(0.05, 0.12, blink),
        .open = said * (0.18 + 0.72 * beat * beat * (0.65 + 0.35 * sin(1.1 * t))),
        .wide = 0.5 * sin(3.1 * t) * said + 0.5 * (1 - said),
        .lean = 210 * lean,
        .clock = (uint32_t)frame,
    };
}

static id<MTLDevice> device(void) {
    static id<MTLDevice> gpu;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ gpu = MTLCreateSystemDefaultDevice(); });
    return gpu;
}

static id<MTLRenderPipelineState> drawing(NSString *name, MTLPixelFormat format) {
    static id<MTLLibrary> library;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSError *error;
        library = [device() newLibraryWithSource:@(shader) options:nil error:&error];
        if (!library) NSLog(@"lens: %@", error);
    });
    MTLRenderPipelineDescriptor *d = MTLRenderPipelineDescriptor.new;
    d.vertexFunction = [library newFunctionWithName:@"whole"];
    d.fragmentFunction = [library newFunctionWithName:name];
    d.colorAttachments[0].pixelFormat = format;
    return [device() newRenderPipelineStateWithDescriptor:d error:nil];
}

static id<MTLRenderCommandEncoder> onto(id<MTLTexture> t, id<MTLRenderPipelineState> with, const Mood *m, id<MTLCommandBuffer> work) {
    MTLRenderPassDescriptor *pass = MTLRenderPassDescriptor.new;
    pass.colorAttachments[0].texture = t;
    pass.colorAttachments[0].loadAction = MTLLoadActionDontCare;
    pass.colorAttachments[0].storeAction = MTLStoreActionStore;
    id<MTLRenderCommandEncoder> e = [work renderCommandEncoderWithDescriptor:pass];
    [e setRenderPipelineState:with];
    [e setFragmentBytes:m length:sizeof *m atIndex:0];
    return e;
}

static const MTLPixelFormat formats[2] = {MTLPixelFormatR8Unorm, MTLPixelFormatRG8Unorm};

void draw_person(CVPixelBufferRef into, int64_t frame) {
    static id<MTLCommandQueue> queue;
    static id<MTLRenderPipelineState> planes[2];
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        queue = [device() newCommandQueue];
        for (int i = 0; i < 2; i++) planes[i] = drawing(i ? @"chroma" : @"luma", formats[i]);
    });
    Mood m = mood(frame);
    id<MTLCommandBuffer> work = [queue commandBuffer];
    for (int i = 0; i < 2; i++) {
        MTLTextureDescriptor *t = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:formats[i] width:CVPixelBufferGetWidthOfPlane(into, i)
                                                                                    height:CVPixelBufferGetHeightOfPlane(into, i) mipmapped:NO];
        t.usage = MTLTextureUsageRenderTarget;
        id<MTLRenderCommandEncoder> e = onto([device() newTextureWithDescriptor:t iosurface:CVPixelBufferGetIOSurface(into) plane:i], planes[i], &m, work);
        [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
        [e endEncoding];
    }
    [work commit];
    [work waitUntilCompleted];
}

bool outline_person(CVPixelBufferRef picture, uint8_t *out, uint32_t w, uint32_t h, float soft, float astray) {
    if (!CVPixelBufferIsPlanar(picture) || CVPixelBufferGetWidth(picture) != 1920 || CVPixelBufferGetHeight(picture) != 1080) return false;
    CVPixelBufferLockBaseAddress(picture, kCVPixelBufferLock_ReadOnly);
    const uint8_t *luma = CVPixelBufferGetBaseAddressOfPlane(picture, 0);
    size_t stride = CVPixelBufferGetBytesPerRowOfPlane(picture, 0);
    // The clock's own dark frame, and its lights.
    bool clock = luma[560 * stride + 330] < 60 && luma[707 * stride + 330] < 60;
    int64_t frame = 0;
    for (int i = 0; i < 16; i++) frame = frame * 2 + (luma[(580 + i / 4 * 36) * stride + 276 + i % 4 * 36] > 128);
    CVPixelBufferUnlockBaseAddress(picture, kCVPixelBufferLock_ReadOnly);
    if (!clock) return false;

    static id<MTLCommandQueue> queue;
    static id<MTLRenderPipelineState> state;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        queue = [device() newCommandQueue];
        state = drawing(@"outline", MTLPixelFormatR8Unorm);
    });
    MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatR8Unorm width:w height:h mipmapped:NO];
    d.usage = MTLTextureUsageRenderTarget;
    id<MTLTexture> t = [device() newTextureWithDescriptor:d];
    Mood m = mood(frame);
    struct { simd_float2 step; float soft, astray; } o = {{1920.0f / w, 1080.0f / h}, soft, astray};
    id<MTLCommandBuffer> work = [queue commandBuffer];
    id<MTLRenderCommandEncoder> e = onto(t, state, &m, work);
    [e setFragmentBytes:&o length:sizeof o atIndex:1];
    [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [e endEncoding];
    [work commit];
    [work waitUntilCompleted];
    [t getBytes:out bytesPerRow:w fromRegion:MTLRegionMake2D(0, 0, w, h) mipmapLevel:0];
    return true;
}

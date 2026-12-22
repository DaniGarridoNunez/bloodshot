// The stand-in for a camera: a drawn person who breathes, looks around, blinks and talks.
#import "capture.h"
#import <Metal/Metal.h>
#import <simd/simd.h>

static const char shader[] = {
#embed "person.metal"
    , 0
};

typedef struct {
    float breath, turn, nod, tilt, blink, open, wide;
    uint32_t clock;
} Mood;

static double ease(double lo, double hi, double x) {
    x = fmax(0, fmin(1, (x - lo) / (hi - lo)));
    return x * x * (3 - 2 * x);
}

// Everything comes from the time alone, so a picture can be made again.
static Mood mood(int64_t frame) {
    double t = (double)frame / PERSON_FPS;
    double phrase = fmod(t, 5.2), said = ease(0.2, 0.45, phrase) * (1 - ease(3.7, 4.1, phrase));
    // Syllables come about five times a second and never quite evenly.
    double beat = sin(2 * M_PI * (2.45 * t + 0.35 * sin(1.7 * t)));
    double blink = fmin(fabs(fmod(t, 3.7) - 1.1), fabs(fmod(t, 6.1) - 4.3));
    return (Mood){
        .breath = sin(2 * M_PI * t / 4.1),
        .turn = 0.62 * sin(0.53 * t) + 0.38 * sin(1.27 * t + 1),
        .nod = 0.5 * sin(0.9 * t + 2) + 0.5 * said * sin(2.6 * t),
        .tilt = 0.028 * sin(0.61 * t + 0.6) + 0.012 * sin(1.9 * t),
        .blink = 1 - ease(0.05, 0.12, blink),
        .open = said * (0.18 + 0.72 * beat * beat * (0.65 + 0.35 * sin(1.1 * t))),
        .wide = 0.5 * sin(3.1 * t) * said + 0.5 * (1 - said),
        .clock = (uint32_t)frame & 0xffff,
    };
}

void draw_person(CVPixelBufferRef into, int64_t frame) {
    static id<MTLCommandQueue> queue;
    static id<MTLRenderPipelineState> planes[2];
    static const MTLPixelFormat formats[2] = {MTLPixelFormatR8Unorm, MTLPixelFormatRG8Unorm};
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        id<MTLDevice> gpu = MTLCreateSystemDefaultDevice();
        queue = [gpu newCommandQueue];
        NSError *error;
        id<MTLLibrary> library = [gpu newLibraryWithSource:@(shader) options:nil error:&error];
        if (!library) NSLog(@"lens: %@", error);
        for (int i = 0; i < 2; i++) {
            MTLRenderPipelineDescriptor *d = MTLRenderPipelineDescriptor.new;
            d.vertexFunction = [library newFunctionWithName:@"whole"];
            d.fragmentFunction = [library newFunctionWithName:i ? @"chroma" : @"luma"];
            d.colorAttachments[0].pixelFormat = formats[i];
            planes[i] = [gpu newRenderPipelineStateWithDescriptor:d error:nil];
        }
    });
    Mood m = mood(frame);
    id<MTLCommandBuffer> work = [queue commandBuffer];
    for (int i = 0; i < 2; i++) {
        MTLTextureDescriptor *t = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:formats[i] width:CVPixelBufferGetWidthOfPlane(into, i)
                                                                                    height:CVPixelBufferGetHeightOfPlane(into, i) mipmapped:NO];
        t.usage = MTLTextureUsageRenderTarget;
        MTLRenderPassDescriptor *pass = MTLRenderPassDescriptor.new;
        pass.colorAttachments[0].texture = [queue.device newTextureWithDescriptor:t iosurface:CVPixelBufferGetIOSurface(into) plane:i];
        pass.colorAttachments[0].loadAction = MTLLoadActionDontCare;
        pass.colorAttachments[0].storeAction = MTLStoreActionStore;
        id<MTLRenderCommandEncoder> e = [work renderCommandEncoderWithDescriptor:pass];
        [e setRenderPipelineState:planes[i]];
        [e setFragmentBytes:&m length:sizeof m atIndex:0];
        [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
        [e endEncoding];
    }
    [work commit];
    [work waitUntilCompleted];
}

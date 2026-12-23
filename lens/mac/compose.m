// The renderer. Preview, stills and export all draw through it, so they show the same picture.
#import "compose.h"
#import <ImageIO/ImageIO.h>

static const char shader[] = {
#embed "compose_types.h"
    ,
#embed "compose.metal"
    ,
#embed "scenery.metal"
    ,
#embed "ink.metal"
    ,
#embed "callout.metal"
    , 0
};

id<MTLDevice> gpu(void) {
    static id<MTLDevice> device;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ device = MTLCreateSystemDefaultDevice(); });
    return device;
}

static id<MTLFunction> shader_function(NSString *name) {
    static id<MTLLibrary> library;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSError *e;
        library = [gpu() newLibraryWithSource:@(shader) options:nil error:&e];
        if (!library) {
            NSLog(@"lens: %@", e);
            abort();
        }
    });
    // `compose` is made once for each mix of these, so that a take without them does not pay for them.
    bool covers = [name containsString:@" covers"], bezel = [name containsString:@" bezel"], crop = [name containsString:@" crop"], callouts = [name containsString:@" callouts"];
    MTLFunctionConstantValues *with = [MTLFunctionConstantValues new];
    [with setConstantValue:&covers type:MTLDataTypeBool atIndex:0];
    [with setConstantValue:&bezel type:MTLDataTypeBool atIndex:1];
    [with setConstantValue:&crop type:MTLDataTypeBool atIndex:2];
    [with setConstantValue:&callouts type:MTLDataTypeBool atIndex:3];
    return [library newFunctionWithName:covers || bezel || crop || callouts ? @"compose" : name constantValues:with error:NULL];
}

// Pipelines are made once each, on first use, by whichever queue needs one first.
static id made_once(NSString *key, id (^make)(void)) {
    static NSMutableDictionary *made;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ made = [NSMutableDictionary dictionary]; });
    @synchronized (made) {
        id state = made[key];
        if (!state) made[key] = state = make();
        return state;
    }
}

id<MTLRenderPipelineState> draw_state(NSString *name, MTLPixelFormat format) {
    return made_once([NSString stringWithFormat:@"%@ %lu", name, format], ^id {
        MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new];
        d.vertexFunction = shader_function(@"cover");
        d.fragmentFunction = shader_function(name);
        MTLRenderPipelineColorAttachmentDescriptor *a = d.colorAttachments[0];
        a.pixelFormat = format;
        bool over = [name isEqual:@"letters"] || [name isEqual:@"arrow"];
        if (over || [name isEqual:@"ink"]) {
            a.blendingEnabled = true;
            a.destinationRGBBlendFactor = a.destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
        }
        if ([name isEqual:@"ink"]) {
            // The share of backdrop goes down with it, but an opaque picture stays opaque.
            a.sourceAlphaBlendFactor = MTLBlendFactorZero;
            a.destinationAlphaBlendFactor = format == MTLPixelFormatRGBA16Float ? MTLBlendFactorOneMinusSourceAlpha : MTLBlendFactorOne;
        }
        return [gpu() newRenderPipelineStateWithDescriptor:d error:NULL];
    });
}

id<MTLComputePipelineState> kernel_state(NSString *name) {
    return made_once(name, ^id { return [gpu() newComputePipelineStateWithFunction:shader_function(name) error:NULL]; });
}

void warm_up(void) {
    draw_state(@"compose", MTLPixelFormatBGRA8Unorm);
    draw_state(@"compose", MTLPixelFormatRGBA8Unorm);
    draw_state(@"mesh", MTLPixelFormatRGBA16Float);
    draw_state(@"compose covers", MTLPixelFormatBGRA8Unorm);
    draw_state(@"compose crop", MTLPixelFormatBGRA8Unorm);
    kernel_state(@"weave");
    draw_state(@"ink", MTLPixelFormatBGRA8Unorm);
    [Ink warmUp];
}

id<MTLTexture> plane_texture(CVPixelBufferRef buffer, size_t plane, MTLPixelFormat format) {
    bool planar = CVPixelBufferIsPlanar(buffer);
    MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:format
        width:planar ? CVPixelBufferGetWidthOfPlane(buffer, plane) : CVPixelBufferGetWidth(buffer)
        height:planar ? CVPixelBufferGetHeightOfPlane(buffer, plane) : CVPixelBufferGetHeight(buffer) mipmapped:NO];
    d.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite | MTLTextureUsageRenderTarget;
    return [gpu() newTextureWithDescriptor:d iosurface:CVPixelBufferGetIOSurface(buffer) plane:plane];
}

id<MTLTexture> private_texture(MTLPixelFormat format, NSUInteger w, NSUInteger h, bool mips) {
    MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:format width:w height:h mipmapped:mips];
    d.usage = MTLTextureUsageShaderRead | MTLTextureUsageRenderTarget;
    d.storageMode = MTLStorageModePrivate;
    return [gpu() newTextureWithDescriptor:d];
}

// Draws into a bitmap in linear light and hands it to the GPU with its mipmaps.
static id<MTLTexture> painted(size_t w, size_t h, void (^paint)(CGContextRef)) {
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceExtendedLinearSRGB);
    CGContextRef c = CGBitmapContextCreate(NULL, w, h, 16, w * 8, space, (uint32_t)kCGImageAlphaPremultipliedLast | kCGBitmapFloatComponents | kCGBitmapByteOrder16Little);
    CGColorSpaceRelease(space);
    CGContextSetInterpolationQuality(c, kCGInterpolationHigh);
    paint(c);
    MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA16Float width:w height:h mipmapped:YES];
    id<MTLTexture> t = [gpu() newTextureWithDescriptor:d];
    [t replaceRegion:MTLRegionMake2D(0, 0, w, h) mipmapLevel:0 withBytes:CGBitmapContextGetData(c) bytesPerRow:w * 8];
    CGContextRelease(c);
    if (t.mipmapLevelCount > 1) {
        id<MTLCommandBuffer> work = [[gpu() newCommandQueue] commandBuffer];
        id<MTLBlitCommandEncoder> blit = [work blitCommandEncoder];
        [blit generateMipmapsForTexture:t];
        [blit endEncoding];
        [work commit];
        [work waitUntilCompleted];
    }
    return t;
}

// Upright, and at most `most` pixels on its longer side. `path` ends in #1 for the second picture of a file, which is
// the dark one of a wallpaper.
static CGImageRef read_image(NSString *path, uint32_t most) {
    size_t at = 0;
    if ([path hasSuffix:@"#1"] && ![NSFileManager.defaultManager fileExistsAtPath:path]) path = [path substringToIndex:path.length - 2], at = 1;
    CGImageSourceRef file = CGImageSourceCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path], NULL);
    if (!file) return NULL;
    NSDictionary *how = @{ (id)kCGImageSourceCreateThumbnailFromImageAlways: @YES, (id)kCGImageSourceCreateThumbnailWithTransform: @YES, (id)kCGImageSourceThumbnailMaxPixelSize: @(most) };
    CGImageRef image = CGImageSourceCreateThumbnailAtIndex(file, at, (__bridge CFDictionaryRef)how);
    CFRelease(file);
    return image;
}

// Draws `image` to fill `w` by `h` pixels of sRGB, and lets go of it. `pixels` may be NULL.
static CGContextRef paint_image(CGImageRef image, size_t w, size_t h, void *pixels) {
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef c = CGBitmapContextCreate(pixels, w, h, 8, w * 4, space, (uint32_t)kCGImageAlphaNoneSkipLast);
    CGColorSpaceRelease(space);
    double iw = CGImageGetWidth(image), ih = CGImageGetHeight(image), k = fmax(w / iw, h / ih);
    CGContextDrawImage(c, CGRectMake((w - iw * k) / 2, (h - ih * k) / 2, iw * k, ih * k), image);
    CGImageRelease(image);
    return c;
}

bool lens_picture(Bytes path, size_t n, uint32_t w, uint32_t h, uint8_t *rgba, size_t cap) {
    if (cap < (size_t)w * h * 4) return false;
    CGImageRef image = read_image(text(path, n), 4 * MAX(w, h));
    if (!image) return false;
    CGContextRelease(paint_image(image, w, h, rgba));
    return true;
}

id<MTLTexture> load_image(NSString *path) {
    CGImageRef image = read_image(path, 4096);
    if (!image) return nil;
    size_t w = CGImageGetWidth(image), h = CGImageGetHeight(image);
    CGContextRef c = paint_image(image, w, h, NULL);
    MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm_sRGB width:w height:h mipmapped:NO];
    id<MTLTexture> t = [gpu() newTextureWithDescriptor:d];
    [t replaceRegion:MTLRegionMake2D(0, 0, w, h) mipmapLevel:0 withBytes:CGBitmapContextGetData(c) bytesPerRow:w * 4];
    CGContextRelease(c);
    return t;
}

// Room around a pointer picture for its shadow, in points.
static const double CURSOR_PAD = 6;

// `draw` gets a context in points, y down, with (0, 0) at the picture's top left.
static id<MTLTexture> cursor_texture(double w, double h, double density, void (^draw)(CGContextRef)) {
    double tw = ceil((w + 2 * CURSOR_PAD) * density), th = ceil((h + 2 * CURSOR_PAD) * density);
    return painted(tw, th, ^(CGContextRef c) {
        CGColorRef black = CGColorCreateSRGB(0, 0, 0, 0.32);
        // Shadow offsets ignore the transform.
        CGContextSetShadowWithColor(c, CGSizeMake(0, -1.6 * density), 3.4 * density, black);
        CGColorRelease(black);
        CGContextTranslateCTM(c, 0, th);
        CGContextScaleCTM(c, tw / (w + 2 * CURSOR_PAD), -th / (h + 2 * CURSOR_PAD));
        CGContextTranslateCTM(c, CURSOR_PAD, CURSOR_PAD);
        CGContextBeginTransparencyLayer(c, NULL);
        draw(c);
        CGContextEndTransparencyLayer(c);
    });
}

static Cursor cursor_shape(double hot_x, double hot_y, double w, double h, id<MTLTexture> t) {
    return (Cursor) { .rect = simd_make_float4(-hot_x - CURSOR_PAD, -hot_y - CURSOR_PAD, w + 2 * CURSOR_PAD, h + 2 * CURSOR_PAD), .texels = simd_make_float2(t.width, t.height) };
}

static NSData *pixels_of(size_t w, size_t h, void (^draw)(CGContextRef)) {
    NSMutableData *out = [NSMutableData dataWithLength:w * h * 4];
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef c = CGBitmapContextCreate(out.mutableBytes, w, h, 8, w * 4, space, (uint32_t)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);
    draw(c);
    CGContextRelease(c);
    return out;
}

// macOS hands out many pointers at two pixels a point, which is soft in a zoomed 4K picture, but keeps
// the drawings they came from. Returns the one that `image` shows, or NULL.
static CGPDFDocumentRef drawing_of(CGImageRef image, double hot_x, double hot_y, double w, double h) {
    NSURL *root = [NSURL fileURLWithPath:@"/System/Library/Frameworks/ApplicationServices.framework/Frameworks/HIServices.framework/Resources/cursors"];
    size_t pw = CGImageGetWidth(image), ph = CGImageGetHeight(image);
    NSData *want = pixels_of(pw, ph, ^(CGContextRef c) { CGContextDrawImage(c, CGRectMake(0, 0, pw, ph), image); });
    CGPDFDocumentRef found = NULL;
    // Edges may differ by their smoothing, whole fingers may not.
    double least = 5;
    for (NSURL *folder in [NSFileManager.defaultManager contentsOfDirectoryAtURL:root includingPropertiesForKeys:nil options:0 error:NULL]) {
        NSDictionary *info = [NSDictionary dictionaryWithContentsOfURL:[folder URLByAppendingPathComponent:@"info.plist"] error:NULL];
        if ([info[@"hotx"] doubleValue] != hot_x || [info[@"hoty"] doubleValue] != hot_y) continue;
        CGPDFDocumentRef file = CGPDFDocumentCreateWithURL((__bridge CFURLRef)[folder URLByAppendingPathComponent:@"cursor.pdf"]);
        CGPDFPageRef page = CGPDFDocumentGetPage(file, 1);
        CGSize size = CGPDFPageGetBoxRect(page, kCGPDFMediaBox).size;
        double miss = INFINITY;
        if (size.width == w && size.height == h) {
            NSData *have = pixels_of(pw, ph, ^(CGContextRef c) {
                CGContextScaleCTM(c, pw / w, ph / h);
                CGContextDrawPDFPage(c, page);
            });
            // Premultiplied colour alone, because the picture has a shadow and the drawing has none.
            const uint8_t *x = want.bytes, *y = have.bytes;
            miss = 0;
            for (size_t i = 0; i < pw * ph; i++) miss += abs(x[4 * i] - y[4 * i]) + abs(x[4 * i + 1] - y[4 * i + 1]) + abs(x[4 * i + 2] - y[4 * i + 2]);
            miss /= 3 * pw * ph;
        }
        if (miss < least) {
            least = miss;
            CGPDFDocumentRelease(found);
            found = file;
        } else CGPDFDocumentRelease(file);
    }
    return found;
}

static id<MTLTexture> pointer_texture(CGImageRef image, double hot_x, double hot_y, double w, double h) {
    double density = CGImageGetWidth(image) / w;
    CGPDFDocumentRef drawn = density < 4 ? drawing_of(image, hot_x, hot_y, w, h) : NULL;
    id<MTLTexture> t = cursor_texture(w, h, drawn ? 10 : fmax(density, 4), ^(CGContextRef c) {
        CGContextTranslateCTM(c, 0, h);
        CGContextScaleCTM(c, 1, -1);
        if (drawn) CGContextDrawPDFPage(c, CGPDFDocumentGetPage(drawn, 1));
        else CGContextDrawImage(c, CGRectMake(0, 0, w, h), image);
    });
    CGPDFDocumentRelease(drawn);
    return t;
}

NSArray<id<MTLTexture>> *load_cursors(NSString *folder, NSMutableData *shapes) {
    NSCursor *system = NSCursor.arrowCursor;
    NSBitmapImageRep *finest = nil;
    for (NSBitmapImageRep *r in system.image.representations) if (r.pixelsWide > finest.pixelsWide) finest = r;
    NSSize size = system.image.size;
    NSPoint hot = system.hotSpot;
    id<MTLTexture> arrow_texture = pointer_texture(finest.CGImage, hot.x, hot.y, size.width, size.height);
    Cursor arrow = cursor_shape(hot.x, hot.y, size.width, size.height, arrow_texture);

    NSMutableArray<id<MTLTexture>> *all = [NSMutableArray array];
    NSString *list = [NSString stringWithContentsOfFile:[folder stringByAppendingPathComponent:@"cursors.txt"] encoding:NSUTF8StringEncoding error:NULL];
    for (NSString *line in [list componentsSeparatedByString:@"\n"]) {
        unsigned n;
        double hot_x, hot_y, w, h;
        if (sscanf(line.UTF8String, "%u %lf %lf %lf %lf", &n, &hot_x, &hot_y, &w, &h) != 5 || n > 4096 || w <= 0 || h <= 0) continue;
        while (all.count <= n) {
            [all addObject:arrow_texture];
            [shapes appendBytes:&arrow length:sizeof arrow];
        }
        NSURL *file = [NSURL fileURLWithPath:[folder stringByAppendingPathComponent:[NSString stringWithFormat:@"cursor-%u.png", n]]];
        CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)file, NULL);
        CGImageRef image = source ? CGImageSourceCreateImageAtIndex(source, 0, NULL) : NULL;
        if (source) CFRelease(source);
        if (!image) continue;
        all[n] = pointer_texture(image, hot_x, hot_y, w, h);
        CGImageRelease(image);
        ((Cursor *)shapes.mutableBytes)[n] = cursor_shape(hot_x, hot_y, w, h, all[n]);
    }
    [all addObject:arrow_texture];
    [shapes appendBytes:&arrow length:sizeof arrow];
    return all;
}

static float smooth(float lo, float hi, float x) {
    x = simd_clamp((x - lo) / (hi - lo), 0, 1);
    return x * x * (3 - 2 * x);
}

static simd_float4 linear(simd_float4 c) {
    for (int i = 0; i < 3; i++) c[i] = c[i] <= 0.04045f ? c[i] / 12.92f : powf((c[i] + 0.055f) / 1.055f, 2.4f);
    return c;
}

static Tone tone_of(const Style *s) {
    const float mid = 0.18f / (1 - 0.18f);
    float light = s->cam_tone.x, warmth = s->cam_tone.y, tint = s->cam_tone.z, punch = s->cam_tone.w;
    simd_float3 gain = simd_make_float3(exp2f(0.3f * warmth + 0.12f * tint), exp2f(-0.05f * warmth - 0.2f * tint), exp2f(-0.5f * warmth + 0.12f * tint));
    float bend = exp2f(0.5f * punch);
    return (Tone) {
        .gain = gain / simd_dot(gain, simd_make_float3(0.2126f, 0.7152f, 0.0722f)),
        // Middle grey stays where it is when only the contrast changes.
        .lift = exp2f(1.4f * light) * powf(mid, 1 - bend),
        .bend = bend,
        .rich = 1 + (s->cam_color < 0 ? 1 : 0.5f) * s->cam_color,
    };
}

static Pose pose(const Frame *f, const Style *s, simd_float2 size) {
    // The backdrop is further away: it grows less than the picture, and slides exactly as much as
    // keeps its edge out of sight whenever the picture's canvas fills the view. It never gets smaller
    // than the view.
    float back = 1 + fmaxf(f->zoom - 1, 0) * 0.6f;
    simd_float2 off = simd_make_float2(f->cx, f->cy) - 0.5f;
    float room = 0.5f * (1 - 1 / back);
    off = f->zoom > 1.0001f ? off * (1 - 1 / back) / (1 - 1 / f->zoom) : 0;
    simd_float2 card = s->card.xy, extent = s->card.zw;
    float half = extent.x * size.x / 2;
    return (Pose) {
        .center = simd_make_float2(f->cx, f->cy) * size,
        .zoom = f->zoom,
        .back_zoom = back,
        .back_center = (simd_clamp(off, -room, room) + 0.5f) * size,
        .tip = (card + simd_make_float2(f->cur_x, f->cur_y) * extent) * size,
        .cam = simd_make_float4(simd_make_float2(f->cam_x, f->cam_y) * size, simd_make_float2(f->cam_w, f->cam_h) * size / 2),
        .cur_scale = f->cur_scale,
        .cam_radius = f->cam_r * size.y,
        .pane = simd_make_float2(f->cut_l - f->cut_r, 1 - f->cut_l - f->cut_r) * half,
    };
}

static Pose between(Pose a, Pose b, float t) {
    return (Pose) {
        .center = simd_mix(a.center, b.center, (simd_float2)t), .zoom = simd_mix(a.zoom, b.zoom, t),
        .back_center = simd_mix(a.back_center, b.back_center, (simd_float2)t), .back_zoom = simd_mix(a.back_zoom, b.back_zoom, t),
        .tip = simd_mix(a.tip, b.tip, (simd_float2)t), .cam = simd_mix(a.cam, b.cam, (simd_float4)t),
        .cur_scale = simd_mix(a.cur_scale, b.cur_scale, t), .cam_radius = simd_mix(a.cam_radius, b.cam_radius, t),
        .pane = simd_mix(a.pane, b.pane, (simd_float2)t),
    };
}

// The part of the camera picture that fills a bubble of `aspect`, mirrored when the style says so. Its
// middle lies `off` from the one of `uv`, as far as there is picture.
static simd_float4 crop(simd_float4 uv, simd_float2 off, simd_float2 texels, float aspect) {
    simd_float2 mid = (uv.xy + uv.zw) / 2, reach = (uv.zw - uv.xy) / 2;
    float have = fabsf(reach.x * texels.x / (reach.y * texels.y));
    if (aspect > have) reach.y *= have / aspect; else reach.x *= aspect / have;
    simd_float2 room = 0.5f - simd_abs(reach);
    mid = simd_clamp(mid + off, 0.5f - room, 0.5f + room);
    return simd_make_float4(mid - reach, mid + reach);
}

@implementation Renderer {
    // The backdrop as last prepared, and what it was made from.
    id<MTLTexture> backdrop;
    id<MTLTexture> backdrop_image;
    Style backdrop_style;
    Cutter *cutter;
    id<MTLTexture> nothing;
    Ink *ink;
    Callouts *callouts;
}

- (instancetype)init {
    self = [super init];
    queue = [gpu() newCommandQueue];
    cutter = [Cutter new];
    MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatR8Unorm width:1 height:1 mipmapped:NO];
    nothing = [gpu() newTextureWithDescriptor:d];
    ink = [Ink new];
    callouts = [Callouts new];
    return self;
}

static void pass(id<MTLCommandBuffer> work, NSString *name, id<MTLTexture> into, const void *bytes, size_t size, id<MTLTexture> from) {
    MTLRenderPassDescriptor *d = [MTLRenderPassDescriptor renderPassDescriptor];
    d.colorAttachments[0].texture = into;
    d.colorAttachments[0].loadAction = MTLLoadActionDontCare;
    d.colorAttachments[0].storeAction = MTLStoreActionStore;
    id<MTLRenderCommandEncoder> e = [work renderCommandEncoderWithDescriptor:d];
    [e setRenderPipelineState:draw_state(name, into.pixelFormat)];
    [e setFragmentBytes:bytes length:size atIndex:0];
    [e setFragmentTexture:from atIndex:0];
    [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [e endEncoding];
}

- (id<MTLTexture>)flat:(simd_float4)color {
    MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA32Float width:1 height:1 mipmapped:NO];
    id<MTLTexture> t = [gpu() newTextureWithDescriptor:d];
    color = linear(color);
    [t replaceRegion:MTLRegionMake2D(0, 0, 1, 1) mipmapLevel:0 withBytes:&color bytesPerRow:16];
    return t;
}

// Fills `t` with a backdrop of five colours. False when `s` has another kind.
static bool paint_scene(const Style *s, float aspect, id<MTLTexture> t, id<MTLCommandBuffer> work) {
    NSString *name = s->bg_kind == BG_MESH ? @"mesh" : s->bg_kind == BG_SILK ? @"silk" : s->bg_kind == BG_WAVES ? @"waves"
        : s->bg_kind == BG_RAYS ? @"rays" : s->bg_kind == BG_PETALS ? @"petals" : nil;
    if (!name) return false;
    Mesh m = { .rgb = { linear(s->bg0), linear(s->bg1), linear(s->bg2), linear(s->bg3), linear(s->bg4) }, .aspect = aspect, .seed = s->bg_seed };
    pass(work, name, t, &m, sizeof m, nil);
    return true;
}

bool lens_scene(const Style *s, uint32_t w, uint32_t h, uint8_t *rgba, size_t cap) {
    if (cap < (size_t)w * h * 4) return false;
    static id<MTLCommandQueue> queue;
    if (!queue) queue = [gpu() newCommandQueue];
    MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm_sRGB width:w height:h mipmapped:NO];
    d.usage = MTLTextureUsageRenderTarget;
    d.storageMode = MTLStorageModeShared;
    id<MTLTexture> t = [gpu() newTextureWithDescriptor:d];
    id<MTLCommandBuffer> work = [queue commandBuffer];
    if (!paint_scene(s, (float)w / h, t, work)) return false;
    [work commit];
    [work waitUntilCompleted];
    [t getBytes:rgba bytesPerRow:w * 4 fromRegion:MTLRegionMake2D(0, 0, w, h) mipmapLevel:0];
    return true;
}

- (id<MTLTexture>)melt:(const Style *)s on:(id<MTLCommandBuffer>)work {
    // The mesh has no detail finer than this. The GPU's own filter fills in the rest. The others have edges.
    float rows = s->bg_kind == BG_MESH ? 540 : 1440;
    id<MTLTexture> t = private_texture(MTLPixelFormatRGBA16Float, lroundf(rows * s->aspect), rows, s->bg_kind != BG_MESH);
    paint_scene(s, s->aspect, t, work);
    return s->bg_kind == BG_MESH ? t : [self soften:t style:s on:work];
}

- (id<MTLTexture>)fit:(id<MTLTexture>)image style:(const Style *)s on:(id<MTLCommandBuffer>)work {
    float have = (float)image.width / image.height;
    simd_float2 part = s->aspect > have ? simd_make_float2(1, have / s->aspect) : simd_make_float2(s->aspect / have, 1);
    float rows = fminf(2160, image.height * part.y);
    id<MTLTexture> t = private_texture(MTLPixelFormatRGBA8Unorm_sRGB, lroundf(rows * s->aspect), lroundf(rows), true);
    pass(work, @"fill", t, &part, sizeof part, image);
    return [self soften:t style:s on:work];
}

// Fills in the smaller sizes of `t`, and blurs it as `s` says.
- (id<MTLTexture>)soften:(id<MTLTexture>)t style:(const Style *)s on:(id<MTLCommandBuffer>)work {
    id<MTLBlitCommandEncoder> blit = [work blitCommandEncoder];
    if (t.mipmapLevelCount > 1) [blit generateMipmapsForTexture:t];
    [blit endEncoding];

    // The blur is as wide on any canvas: a share of its height, gentler at the low end of the slider.
    float sigma = 0.07f * s->bg_blur * sqrtf(s->bg_blur) * t.height;
    if (sigma < 0.5f) return t;
    float lod = 0;
    while (sigma > 12) sigma /= 2, lod++;
    NSUInteger w = MAX(t.width >> (int)lod, 1ul), h = MAX(t.height >> (int)lod, 1ul);
    id<MTLTexture> half_done = private_texture(MTLPixelFormatRGBA16Float, w, h, false), done = private_texture(MTLPixelFormatRGBA16Float, w, h, false);
    pass(work, @"blur", half_done, &(Blur) { .step = { 1.0f / w, 0 }, .sigma = sigma, .lod = lod }, sizeof(Blur), t);
    pass(work, @"blur", done, &(Blur) { .step = { 0, 1.0f / h }, .sigma = sigma }, sizeof(Blur), half_done);
    return done;
}

- (id<MTLTexture>)behind:(Plan *)plan on:(id<MTLCommandBuffer>)work {
    const Style *s = &plan->style, *was = &backdrop_style;
    id<MTLTexture> image = s->bg_kind == BG_IMAGE ? plan->image.texture : nil;
    bool same = backdrop && s->bg_kind == was->bg_kind && image == backdrop_image && s->aspect == was->aspect && s->bg_seed == was->bg_seed
        && s->bg_blur == was->bg_blur && !memcmp(&s->bg0, &was->bg0, 5 * sizeof s->bg0);
    if (same) return backdrop;
    // A picture that is not there leaves its colour.
    bool drawn = s->bg_kind != BG_COLOR && s->bg_kind != BG_IMAGE;
    backdrop = image ? [self fit:image style:s on:work] : drawn ? [self melt:s on:work] : [self flat:s->bg0];
    backdrop_image = image;
    backdrop_style = *s;
    return backdrop;
}

- (void)draw:(double)t every:(double)dt plan:(Plan *)plan take:(Take *)take screen:(Still *)screen
      camera:(Still *)camera into:(id<MTLTexture>)out on:(id<MTLCommandBuffer>)work {
    id<MTLTexture> back = [self behind:plan on:work];
    const Style *s = &plan->style;
    const Frame *f = (const Frame *)plan->frames.bytes + [plan at:t], *last = (const Frame *)plan->frames.bytes + [plan at:t - dt];
    simd_float2 size = simd_make_float2(out.width, out.height);
    float unit = s->cur_pt * size.y;

    Shot shot = {
        .now = pose(f, s, size),
        .size = size,
        .card = simd_make_float4((s->card.xy + s->card.zw / 2) * size, s->card.zw * size / 2),
        .screen = screen->source,
        .radius = s->radius * size.y,
        .bezel = s->bezel * size.y,
        .shadow = s->shadow,
        .cur_alpha = f->cur_alpha,
        .levels = out.pixelFormat == MTLPixelFormatRGBA16Float ? 0 : 255,
    };
    simd_float2 texels = screen->source.size;
    shot.screen.part.xy = rint(s->crop.xy * texels);
    shot.screen.part.zw = rint((s->crop.xy + s->crop.zw) * texels);
    shot.was = [plan runsOn:t - dt to:t] ? between(shot.now, pose(last, s, size), s->motion_blur) : shot.now;

    const Cursor *shapes = take->cursor_shapes.bytes;
    NSUInteger shape = MIN(f->shape, take->cursors.count - 1);
    shot.cursor = shapes[shape].rect * unit;
    shot.cursor_texels = shapes[shape].texels;

    if (s->ring > 0 && f->ring_t < 1) {
        float age = f->ring_t, left = 1 - age;
        float grown = 1 - left * left * left;
        shot.ring = (s->card.xy + simd_make_float2(f->ring_x, f->ring_y) * s->card.zw) * size;
        shot.ring_radius = (4 + 14 * grown) * unit;
        shot.ring_width = (1.6f - 0.9f * grown) * unit;
        shot.ring_rgba = linear(s->ring_rgba);
        shot.ring_rgba.w *= left * sqrtf(left) * fminf(1, age * 12);
    }

    // Without its mask a camera would show the room that nobody should see.
    bool filmed = camera && [take->camera covers:f->src - take->cam_start] && (!s->cam_back || camera->mask);
    if (filmed && f->cam_alpha > 0 && f->cam_h > 0) {
        if (s->cam_back) camera = [cutter cut:camera how:s->cam_back on:work];
        // A camera that fills the canvas has no rim and nothing to cast a shadow on.
        float rim = 1 - smooth(0.8f, 1, fminf(f->cam_w, f->cam_h));
        shot.camera = camera->source;
        shot.cam_uv = crop(s->cam_uv, simd_make_float2(f->cam_dx, f->cam_dy) + slip, camera->source.size, shot.now.cam.z / shot.now.cam.w);
        shot.cam_alpha = f->cam_alpha;
        shot.cam_border = s->cam_border * size.y * rim;
        shot.cam_border_rgba = linear(s->cam_border_rgba);
        shot.cam_shadow = s->cam_shadow * rim;
        shot.cam_squircle = s->cam_squircle;
        shot.toned = simd_any(s->cam_tone != 0) || s->cam_color != 0;
        if (shot.toned) shot.tone = tone_of(s);
        // It was not there before, so it has come from nowhere.
        if (last->cam_alpha <= 0) shot.was.cam = shot.now.cam;
    }

    double speed = [plan speedAt:t], opened = [plan runsOn:t - dt to:t] ? last->src : f->src;
    id<MTLBuffer> weave, boxes = lay_covers(plan, take->screen, f->src, speed, &shot, screen, work, &weave), loupes = lay_loupes(plan, opened, f->src, speed, &shot);
    id<MTLTexture> notes = [callouts draw:plan at:f->src speed:speed over:&shot on:work];

    MTLRenderPassDescriptor *d = [MTLRenderPassDescriptor renderPassDescriptor];
    d.colorAttachments[0].texture = out;
    d.colorAttachments[0].loadAction = MTLLoadActionDontCare;
    d.colorAttachments[0].storeAction = MTLStoreActionStore;
    id<MTLRenderCommandEncoder> e = [work renderCommandEncoderWithDescriptor:d];
    NSString *painter = [NSString stringWithFormat:@"compose%@%@%@%@", boxes || loupes ? @" covers" : @"", s->bezel > 0 ? @" bezel" : @"",
        s->crop.z < 1 || s->crop.w < 1 ? @" crop" : @"", notes ? @" callouts" : @""];
    [e setRenderPipelineState:draw_state(painter, out.pixelFormat)];
    [e setFragmentBytes:&shot length:sizeof shot atIndex:0];
    [e setFragmentBuffer:boxes offset:0 atIndex:1];
    [e setFragmentBuffer:weave offset:0 atIndex:2];
    [e setFragmentBuffer:loupes offset:0 atIndex:3];
    [e setFragmentTexture:back atIndex:0];
    [e setFragmentTexture:screen->plane[0] atIndex:1];
    [e setFragmentTexture:screen->plane[1] atIndex:2];
    [e setFragmentTexture:shot.cam_alpha > 0 ? camera->plane[0] : nothing atIndex:3];
    [e setFragmentTexture:shot.cam_alpha > 0 ? camera->plane[1] : nothing atIndex:4];
    [e setFragmentTexture:take->cursors[shape] atIndex:5];
    [e setFragmentTexture:notes atIndex:6];
    [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    if (plan->labels.length) {
        [e setRenderPipelineState:draw_state(@"ink", out.pixelFormat)];
        [ink draw:plan frame:[plan at:t] size:size on:e];
    }
    [e endEncoding];
    [work addCompletedHandler:^(id<MTLCommandBuffer> done) { (void)screen; (void)camera; }];
}

@end

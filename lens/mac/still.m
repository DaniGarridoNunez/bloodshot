// Single pictures of the finished video, made in the background.
#import "compose.h"
#import <ImageIO/ImageIO.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include <dirent.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

static NSString *const unreadable = @"This moment of the recording cannot be read.";

// The composed picture at output second `at`, or NULL. Waits for the decoder and the GPU.
static CGImageRef picture(Plan *plan, Take *take, double at, uint32_t w, uint32_t h) {
    if (!take || plan.count == 0) return NULL;
    Feed *feed = [[Feed alloc] initWithPlan:plan take:take every:1];
    Still *screen, *camera;
    bool ok = [feed at:at screen:&screen camera:&camera];
    [feed stop];
    if (!ok) return NULL;
    MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:w height:h mipmapped:NO];
    d.usage = MTLTextureUsageRenderTarget;
    d.storageMode = MTLStorageModeShared;
    id<MTLTexture> t = [gpu() newTextureWithDescriptor:d];
    Renderer *renderer = [Renderer new];
    id<MTLCommandBuffer> work = [renderer->queue commandBuffer];
    [renderer draw:at every:1.0 / plan->fps plan:plan take:take screen:screen camera:camera into:t on:work];
    [work commit];
    [work waitUntilCompleted];
    NSMutableData *pixels = [NSMutableData dataWithLength:(size_t)w * h * 4];
    [t getBytes:pixels.mutableBytes bytesPerRow:w * 4 fromRegion:MTLRegionMake2D(0, 0, w, h) mipmapLevel:0];
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGDataProviderRef bytes = CGDataProviderCreateWithCFData((__bridge CFDataRef)pixels);
    CGImageRef image = CGImageCreate(w, h, 8, 32, w * 4, space, (uint32_t)kCGImageAlphaNoneSkipFirst | kCGBitmapByteOrder32Little, bytes, NULL, false, kCGRenderingIntentDefault);
    CGDataProviderRelease(bytes);
    CGColorSpaceRelease(space);
    return image;
}

static NSData *encoded(CGImageRef image, UTType *type, NSDictionary *how) {
    NSMutableData *out = [NSMutableData data];
    CGImageDestinationRef file = CGImageDestinationCreateWithData((__bridge CFMutableDataRef)out, (__bridge CFStringRef)type.identifier, 1, NULL);
    CGImageDestinationAddImage(file, image, (__bridge CFDictionaryRef)how);
    bool ok = CGImageDestinationFinalize(file);
    CFRelease(file);
    return ok ? out : nil;
}

static _Atomic uint32_t phase;

void lens_still(double at, uint32_t w, uint32_t h, Bytes path, size_t n) {
    phase = WORKING;
    NSString *file = text(path, n);
    Plan *plan = open_plan;
    Opening *o = opening;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        dispatch_sync(loading(), ^{});
        CGImageRef image = picture(plan, o.take, at, w, h);
        [NSFileManager.defaultManager createDirectoryAtPath:file.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:NULL];
        bool ok = image && [encoded(image, [file hasSuffix:@".jpg"] ? UTTypeJPEG : UTTypePNG, nil) writeToFile:file atomically:YES];
        if (!ok) lens_fail((image ? [NSString stringWithFormat:@"“%@” could not be saved in “%@”.", file.lastPathComponent, file.stringByDeletingLastPathComponent.lastPathComponent] : unreadable).UTF8String);
        CGImageRelease(image);
        phase = ok ? DONE : FAILED;
    });
}

void lens_stilled(Job *out) { *out = (Job) { .phase = phase }; }

// Makes `data` the file `name` in the folder `into`, in one step. It lies in the folder `beside` before that.
static void put(NSData *data, int beside, int into, const char *name) {
    const char *draft = ".picture";
    int fd = openat(beside, draft, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0644);
    if (fd < 0) return;
    bool ok = data && write(fd, data.bytes, data.length) == (ssize_t)data.length;
    close(fd);
    if (!ok || renameat(beside, draft, into, name)) unlinkat(beside, draft, 0);
}

// Which edit a recording has. Writing one puts a new file in its place.
typedef struct { ino_t file; struct timespec at; bool waits; } Edited;

static Edited edited(int take) {
    struct stat st = {};
    fstatat(take, "edit.json", &st, 0);
    Edited e = { st.st_ino, st.st_mtimespec, false };
    // What the person did last waits beside it for as long as an agent is at work. See bloodshot/agents.blood.
    int again = openat(take, ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC);
    DIR *all = again < 0 ? NULL : fdopendir(again);
    for (struct dirent *f; all && (f = readdir(all));) e.waits |= !strncmp(f->d_name, "waiting-", 8);
    if (all) closedir(all);
    return e;
}

static bool same(Edited a, Edited b) {
    return a.file == b.file && a.at.tv_sec == b.at.tv_sec && a.at.tv_nsec == b.at.tv_nsec && !a.waits && !b.waits;
}

void lens_poster(double at, uint32_t w, uint32_t h, Bytes dir, size_t n) {
    static dispatch_group_t making;
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        making = dispatch_group_create();
        queue = dispatch_queue_create("bloodshot.poster", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0));
        // Bloodshot may be on its way out, with no window left. It takes a moment.
        atexit_b(^{ dispatch_group_wait(making, dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC)); });
    });
    // Held open, because the folder may get another name before the pictures are there.
    int take = open(text(dir, n).fileSystemRepresentation, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
    if (take < 0) return;
    Plan *plan = open_plan;
    Opening *o = opening;
    Edited of = edited(take);
    dispatch_group_async(making, queue, ^{
        dispatch_sync(loading(), ^{});
        // An agent that changes one thing after the other needs only the last.
        CGImageRef image = same(of, edited(take)) ? picture(plan, o.take, at, w, h) : NULL;
        int look = image && (!mkdirat(take, "QuickLook", 0755) || errno == EEXIST) ? openat(take, "QuickLook", O_RDONLY | O_DIRECTORY | O_CLOEXEC) : -1;
        if (look >= 0) {
            NSDictionary *fine = @{ (id)kCGImageDestinationLossyCompressionQuality: @0.85 }, *small = @{ (id)kCGImageDestinationLossyCompressionQuality: @0.85, (id)kCGImageDestinationImageMaxPixelSize: @1024 };
            // The Finder looks at the time of the recording's folder to know that there is a new one, and that
            // changes with every file that comes or goes right in it.
            NSData *preview = encoded(image, UTTypeJPEG, fine), *thumbnail = encoded(image, UTTypeJPEG, small);
            // Somebody may have hidden something meanwhile, also between these two looks. Whoever writes an edit takes
            // the pictures away after it, so none of an older one stays, whichever of the two comes last.
            if (same(of, edited(take))) {
                put(preview, take, look, "Preview.jpg");
                put(thumbnail, take, look, "Thumbnail.jpg");
                if (!same(of, edited(take))) unlinkat(look, "Preview.jpg", 0), unlinkat(look, "Thumbnail.jpg", 0);
            }
            close(look);
        }
        CGImageRelease(image);
        close(take);
    });
}

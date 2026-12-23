// Where the face is, looked for a few times a second all through a camera film. What was found is kept
// beside the take as `faces.bin`, one `Face` after the other.
#import "compose.h"
#import <CoreML/CoreML.h>
#import <Vision/Vision.h>

enum { LOOKS = 5 }; // A second.

// Vision on the GPU, because the neural engine can hang for half a minute and then fail. A look takes 8 ms
// there and 2 ms of the CPU. A person mask, which holds the face too, takes three times that.
VNDetectFaceRectanglesRequest *face_request(void) {
    VNDetectFaceRectanglesRequest *r = [VNDetectFaceRectanglesRequest new];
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

// The largest of `found`, but rather the one that was there before than a larger one elsewhere. Vision counts
// from the bottom.
static Face pick(NSArray<VNFaceObservation *> *found, const Face *before) {
    Face best = {};
    double most = 0;
    for (VNFaceObservation *o in found) {
        CGRect r = o.boundingBox;
        Face f = { .x = r.origin.x, .y = 1 - CGRectGetMaxY(r), .w = r.size.width, .h = r.size.height };
        double worth = f.w * f.h;
        if (before) worth /= 1 + 8 * hypot(f.x + f.w / 2 - before->x - before->w / 2, f.y + f.h / 2 - before->y - before->h / 2);
        if (worth > most) most = worth, best = f;
    }
    return best;
}

@implementation Faces {
    Film *camera;
    double cam_start;
    NSString *file;
    uint32_t count;
    dispatch_once_t begun;
    _Atomic uint32_t phase;
    NSMutableData *rows;
}

- (instancetype)initWithCamera:(Film *)film start:(double)start folder:(NSString *)folder {
    self = [super init];
    camera = film;
    cam_start = start;
    file = [folder stringByAppendingPathComponent:@"faces.bin"];
    count = ceil(film->duration * LOOKS);
    rows = [NSMutableData dataWithContentsOfFile:file];
    if (rows.length == count * sizeof(Face)) phase = DONE;
    else rows = [NSMutableData data];
    return self;
}

- (Job)job {
    @synchronized (rows) { return (Job) { .bytes = phase == DONE ? rows.length : 0, .phase = phase, .progress = count ? (float)(rows.length / sizeof(Face)) / count : 1 }; }
}

- (size_t)rows:(uint64_t)from into:(Face *)out cap:(size_t)cap {
    @synchronized (rows) {
        size_t n = rows.length / sizeof *out;
        if (from >= n) return 0;
        n = MIN(n - from, cap);
        memcpy(out, (const Face *)rows.bytes + from, n * sizeof *out);
        return n;
    }
}

- (void)look {
    if (phase == DONE) return;
    dispatch_once(&begun, ^{
        phase = WORKING;
        // Nobody else holds this while it looks, so closing the take ends the work.
        __weak Faces *weak = self;
        Film *film = camera;
        uint32_t n = count;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ [Faces look:n in:film for:weak]; });
    });
}

+ (void)look:(uint32_t)n in:(Film *)film for:(__weak Faces *)weak {
    VNDetectFaceRectanglesRequest *find = face_request();
    VNSequenceRequestHandler *vision = [VNSequenceRequestHandler new];
    Lane *lane = [[Lane alloc] initWithFilm:film];
    NSError *error;
    Face last = {};
    for (uint32_t i = 0; i < n && !error; i++) @autoreleasepool {
        uint32_t list[4], ahead = 0;
        for (uint32_t k = i; k < n && ahead < 4; k++) list[ahead++] = [film at:(double)k / LOOKS];
        [lane want:list count:ahead];
        Still *p = [lane wait:list[0]];
        Faces *f = weak;
        if (!f) break;
        // Nobody is in a damaged picture.
        Face row = {};
        if (p && [vision performRequests:@[ find ] onCVPixelBuffer:p->buffer error:&error]) row = pick(find.results, last.h > 0 ? &last : NULL);
        if (row.h > 0) last = row;
        row.t = (double)i / LOOKS + f->cam_start;
        @synchronized (f->rows) { [f->rows appendBytes:&row length:sizeof row]; }
    }
    [lane stop];
    Faces *f = weak;
    if (!f) return;
    // A folder that cannot be written costs another pass the next time, and nothing now.
    if (!error) [f->rows writeToFile:f->file atomically:YES];
    else lens_fail([NSString stringWithFormat:@"The face in the camera could not be found. %@", error.localizedDescription].UTF8String);
    f->phase = error ? FAILED : DONE;
}

@end

// Finds the faces on a screen, from a profile picture to a person in a video call. Vision sees a face only when it
// is a twentieth as wide as the picture it is given, and a look costs the same at any size. So whatever looks like
// a photo is cut out of the screen, and many cuttings go onto one sheet.
#import "compose.h"
#import <Accelerate/Accelerate.h>
#import <Vision/Vision.h>

enum {
    SHEET = 1200, // Pixels. Vision finds fewer faces on a smaller one.
    STEP = 3,
};

typedef struct {
    int x, y, side; // Pixels of the screen.
    float light;    // How bright its middle is, of 255.
    bool profile;   // All of a small photo, not a part of one.
} Clipping;

// What a row says about the place of a face in place of a millisecond. See reel/hide.blood.
enum : uint32_t { BARE = UINT32_MAX - 1, LEFT = UINT32_MAX };

// A face that is not found any more, and the last millisecond at which it was. Its picture may still be there: a head
// that turns away looks like a wall to Vision.
typedef struct { CGRect at; uint32_t seen; } Missed;

@implementation Crowd {
    VNDetectFaceRectanglesRequest *find;
    CVPixelBufferRef sheet;
    NSMutableData *clippings[3]; // Profile pictures, larger photos, and those that need a sheet for themselves.
    NSMutableData *faces; // All that are on the screen.
    NSMutableData *missed;
    uint8_t *photo; // Which blocks of the picture are part of a photo.
    int block;      // Pixels.
    uint32_t looked; // The millisecond of the look before.
    // Every `STEP`th pixel of the luma of the look before, and since which millisecond it is like that.
    uint8_t *before;
    uint32_t *since;
}

// How many clippings a sheet has across. Vision misses some small faces by a hair, and at another size it misses
// others. So profile pictures without a face are looked at once more.
static const struct { int kind, across; } LOOKS[] = { { 0, 6 }, { 0, 4 }, { 1, 2 }, { 2, 1 } };

- (instancetype)init {
    self = [super init];
    find = face_request();
    CVPixelBufferCreate(NULL, SHEET, SHEET, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, (__bridge CFDictionaryRef)@{ (id)kCVPixelBufferIOSurfacePropertiesKey: @{} }, &sheet);
    for (int i = 0; i < 3; i++) clippings[i] = NSMutableData.new;
    faces = NSMutableData.new, missed = NSMutableData.new;
    return self;
}

- (void)dealloc { CVPixelBufferRelease(sheet), free(before), free(since), free(photo); }

// Whether the pixel whose colours are at `c` can be part of a photo: it has a colour, and the pixels beside it another.
// Letters have none, and the colour of a button stays the same.
static bool varies(const uint8_t *c, size_t row) {
    return abs(c[0] - 128) + abs(c[1] - 128) > 6 && (c[0] != c[2] || c[1] != c[3] || c[0] != c[row] || c[1] != c[row + 1]);
}

// Whether a block of `size` pixels is part of a photo.
static bool is_photo(const uint8_t *c, size_t row, int size) {
    int n = 0;
    for (int y = 0; y < size / 2; y++, c += row) for (int x = 0; x < size; x += 2) n += varies(c + x, row);
    return n * 16 > size * size;
}

// How many of the lines of pixels from `c` on are one colour from end to end, at most `most`. A line is `n` long and
// goes by `along`, the next one is `next` away.
static int bare(const uint8_t *c, int n, ptrdiff_t along, ptrdiff_t next, int most) {
    for (int k = 0; k < most; k++) for (int i = 1; i < n; i++) if (abs(c[k * next + i * along] - c[k * next]) > 2) return k;
    return most;
}

// Whether one of the faces that did not change is in `r`.
- (bool)knows:(CGRect)r {
    const CGRect *f = faces.bytes;
    for (size_t i = 0; i < faces.length / sizeof *f; i++) if (CGRectContainsPoint(r, CGPointMake(CGRectGetMidX(f[i]), CGRectGetMidY(f[i])))) return true;
    return false;
}

// Squares along the longer side of a photo at `x, y`, half over each other, so that one of them has all of a face. They
// are a little narrower than the photo: Vision finds more faces when nothing else is around them.
- (void)clip:(int)x :(int)y :(int)w :(int)h of:(CVPixelBufferRef)screen block:(int)size {
    int side = MIN(w, h) * 10 / 11, way = MAX(w, h) - side, n = way * 3 > side ? (way * 2 + side - 1) / side : 0;
    const uint8_t *luma = CVPixelBufferGetBaseAddressOfPlane(screen, 0);
    size_t row = CVPixelBufferGetBytesPerRowOfPlane(screen, 0);
    for (int i = 0; i <= n; i++) {
        int along = n ? way * i / n : way / 2, over = (MIN(w, h) - side) / 2;
        Clipping c = { (x + (w > h ? along : over)) & ~1, (y + (w > h ? over : along)) & ~1, side, 0, false };
        enum { N = 24 };
        double sum = 0, squares = 0;
        for (int j = 0; j < N * N; j++) {
            double l = luma[(c.y + side * 3 / 10 + j / N * side * 2 / 5 / N) * row + c.x + side * 3 / 10 + j % N * side * 2 / 5 / N];
            sum += l, squares += l * l;
        }
        c.light = sum / N / N;
        // A wall behind somebody has no eyes.
        if (squares / N / N < c.light * c.light * 1.01) continue;
        int kind = side <= 12 * size ? 0 : side <= 75 * size ? 1 : 2;
        if (kind == 0 && [self knows:CGRectMake(c.x, c.y, side, side)]) continue;
        c.profile = kind == 0 && n == 0;
        [clippings[kind] appendBytes:&c length:sizeof c];
    }
}

- (void)photos:(CVPixelBufferRef)screen in:(const bool *)changed {
    int width = (int)CVPixelBufferGetWidth(screen), height = (int)CVPixelBufferGetHeight(screen);
    // Eight points.
    int size = width < FINE ? 8 : 16, w = width / size, h = height / size;
    const uint8_t *colour = CVPixelBufferGetBaseAddressOfPlane(screen, 1);
    size_t row = CVPixelBufferGetBytesPerRowOfPlane(screen, 1);
    const uint8_t *luma = CVPixelBufferGetBaseAddressOfPlane(screen, 0);
    ptrdiff_t line = CVPixelBufferGetBytesPerRowOfPlane(screen, 0);
    block = size;
    if (!photo) photo = malloc(w * h);
    for (int i = 0; i < w * h; i++) photo[i] = is_photo(colour + i / w * size / 2 * row + i % w * size, row, size);
    int *todo = malloc(w * h * sizeof *todo);
    for (int first = 0; first < w * h; first++) {
        if (photo[first] != 1) continue;
        int n = 0, x0 = w, y0 = h, x1 = 0, y1 = 0;
        bool here = false;
        photo[first] = 2;
        for (todo[n++] = first; n;) {
            int i = todo[--n], x = i % w, y = i / w;
            x0 = MIN(x0, x), y0 = MIN(y0, y), x1 = MAX(x1, x + 1), y1 = MAX(y1, y + 1);
            here = here || changed[y * size / BAND];
            for (int v = MAX(y - 1, 0); v <= MIN(y + 1, h - 1); v++) for (int u = MAX(x - 1, 0); u <= MIN(x + 1, w - 1); u++) {
                if (photo[v * w + u] == 1) photo[v * w + u] = 2, todo[n++] = v * w + u;
            }
        }
        if (!here || x1 - x0 < 2 || y1 - y0 < 2) continue;
        // From blocks to pixels. The photo ends in the outermost ones or a little beyond, where the page has one colour.
        x0 = MAX(x0 - 1, 0) * size, y0 = MAX(y0 - 1, 0) * size, x1 = MIN(x1 + 1, w) * size, y1 = MIN(y1 + 1, h) * size;
        const uint8_t *c = luma + y0 * line + x0;
        int wide = x1 - x0, high = y1 - y0;
        int left = bare(c, high, line, 1, 2 * size), right = bare(c + wide - 1, high, line, -1, 2 * size);
        int top = bare(c, wide, 1, line, 2 * size), bottom = bare(c + (high - 1) * line, wide, 1, -line, 2 * size);
        [self clip:x0 + left :y0 + top :wide - left - right :high - top - bottom of:screen block:size];
    }
    free(todo);
}

static void clear(CVPixelBufferRef p) {
    for (int plane = 0; plane < 2; plane++) memset(CVPixelBufferGetBaseAddressOfPlane(p, plane), plane ? 128 : 240, CVPixelBufferGetBytesPerRowOfPlane(p, plane) * CVPixelBufferGetHeightOfPlane(p, plane));
}

// Room around each, or two halves would make a face.
static CGRect place(int i, int across) {
    double cell = SHEET / across, gap = cell / 20;
    return CGRectMake(i % across * cell + gap, i / across * cell + gap, cell - 2 * gap, cell - 2 * gap);
}

// Puts a clipping at `r`, its middle as bright as that of every other. Vision overlooks more dark faces than light ones.
static void paste(CVPixelBufferRef from, Clipping c, CVPixelBufferRef to, CGRect r) {
    vImage_Buffer d[2];
    for (int plane = 0; plane < 2; plane++) {
        size_t a = CVPixelBufferGetBytesPerRowOfPlane(from, plane), b = CVPixelBufferGetBytesPerRowOfPlane(to, plane), half = plane + 1, size = (size_t)r.size.width / 2 * 2 / half;
        // Both planes have as many bytes in a row as there are pixels.
        vImage_Buffer s = { (uint8_t *)CVPixelBufferGetBaseAddressOfPlane(from, plane) + c.y / half * a + c.x, c.side / half, c.side / half, a };
        d[plane] = (vImage_Buffer){ (uint8_t *)CVPixelBufferGetBaseAddressOfPlane(to, plane) + (size_t)r.origin.y / 2 * 2 / half * b + (size_t)r.origin.x / 2 * 2, size, size, b };
        if (plane) vImageScale_CbCr8(&s, &d[1], NULL, kvImageNoFlags);
        else vImageScale_Planar8(&s, &d[0], NULL, kvImageNoFlags);
    }
    uint8_t table[256];
    for (int i = 0; i < 256; i++) table[i] = fminf(255, i * fmaxf(1, 165 / fmaxf(c.light, 16)));
    vImageTableLookUp_Planar8(&d[0], &d[0], table, kvImageNoFlags);
}

// The face of a profile picture, as large as it must be for its cover to hide all of the picture. A cover beside
// which an ear can be seen looks like a mistake. `reel/hide.blood` adds 0.3 of the width at each side, half of the
// height above and a quarter below.
static CGRect middle(Clipping c) {
    double all = c.side * 1.2, w = all / 1.6, h = all / 1.75;
    return CGRectMake(c.x - c.side * 0.1 + w * 0.3, c.y - c.side * 0.1 + h * 0.5, w, h);
}

// Adds a face, or makes one of two that are the same: a square that clippings through a face finds a part of it.
static void add(NSMutableData *faces, CGRect f) {
    CGRect *all = faces.mutableBytes;
    for (size_t i = 0; i < faces.length / sizeof f; i++) {
        CGRect both = CGRectIntersection(all[i], f);
        double least = fmin(all[i].size.width * all[i].size.height, f.size.width * f.size.height);
        if (both.size.width * both.size.height < least / 2) continue;
        if (f.size.width > all[i].size.width) all[i] = f;
        return;
    }
    [faces appendBytes:&f length:sizeof f];
}

// Notes what changed in the picture since the look before.
- (void)compare:(CVPixelBufferRef)screen at:(uint32_t)ms {
    size_t w = (CVPixelBufferGetWidth(screen) + STEP - 1) / STEP, h = (CVPixelBufferGetHeight(screen) + STEP - 1) / STEP, row = CVPixelBufferGetBytesPerRowOfPlane(screen, 0);
    const uint8_t *luma = CVPixelBufferGetBaseAddressOfPlane(screen, 0);
    if (!before) before = calloc(w * h, 1), since = calloc(w * h, sizeof *since);
    for (size_t y = 0; y < h; y++) for (size_t x = 0; x < w; x++) {
        uint8_t now = luma[y * STEP * row + x * STEP], *was = &before[y * w + x];
        // As much as the search lets the encoder change.
        if (abs(now - *was) > 24) since[y * w + x] = ms;
        *was = now;
    }
}

// Since when the picture in `r` is what it is now.
- (uint32_t)since:(CGRect)r in:(CVPixelBufferRef)screen {
    int width = (int)CVPixelBufferGetWidth(screen), height = (int)CVPixelBufferGetHeight(screen), w = (width + STEP - 1) / STEP;
    uint32_t last = 0;
    for (int y = MAX(0, r.origin.y) / STEP + 1; y * STEP < MIN(height, CGRectGetMaxY(r)); y++) for (int x = MAX(0, r.origin.x) / STEP + 1; x * STEP < MIN(width, CGRectGetMaxX(r)); x++) last = MAX(last, since[y * w + x]);
    return last;
}

// What a cover for `face` would hide.
static CGRect around(CGRect face) {
    return CGRectMake(face.origin.x - face.size.width * 0.3, face.origin.y - face.size.height * 0.5, face.size.width * 1.6, face.size.height * 1.75);
}

// Whether most of the picture in `r` changed from `ms` on. At one look not a fifth does around somebody who talks, and
// more than half when a photo or a page goes away.
- (bool)turned:(CGRect)r since:(uint32_t)ms in:(CVPixelBufferRef)screen {
    int width = ((int)CVPixelBufferGetWidth(screen) + STEP - 1) / STEP, height = ((int)CVPixelBufferGetHeight(screen) + STEP - 1) / STEP;
    int n = 0, changed = 0;
    for (int y = MAX(0, r.origin.y) / STEP; y < MIN(height, CGRectGetMaxY(r) / STEP); y++) for (int x = MAX(0, r.origin.x) / STEP; x < MIN(width, CGRectGetMaxX(r) / STEP); x++) n++, changed += since[y * width + x] >= ms;
    return changed * 2 > n;
}

// Whether one of `faces` can be the one at `f`. As `same_face` in reel/hide.blood has it, which stops waiting for a
// face at the same moment.
- (bool)finds:(CGRect)f {
    const CGRect *all = faces.bytes;
    for (size_t i = 0; i < faces.length / sizeof *all; i++) {
        double w = fmin(all[i].size.width, f.size.width), h = fmin(all[i].size.height, f.size.height);
        if (w * 1.6 > fmax(all[i].size.width, f.size.width) && fabs(CGRectGetMidX(all[i]) - CGRectGetMidX(f)) < w * 0.6 && fabs(CGRectGetMidY(all[i]) - CGRectGetMidY(f)) < h * 0.6) return true;
    }
    return false;
}

// Whether there is hardly a photo in `r` but those of the faces that were found.
- (bool)bare:(CGRect)r in:(CVPixelBufferRef)screen {
    int w = (int)CVPixelBufferGetWidth(screen) / block, h = (int)CVPixelBufferGetHeight(screen) / block, all = 0, n = 0;
    const CGRect *f = faces.bytes;
    for (int y = MAX(0, r.origin.y) / block; y < MIN(h, CGRectGetMaxY(r) / block); y++) for (int x = MAX(0, r.origin.x) / block; x < MIN(w, CGRectGetMaxX(r) / block); x++) {
        bool other = photo[y * w + x];
        for (size_t i = 0; other && i < faces.length / sizeof *f; i++) other = !CGRectContainsPoint(around(f[i]), CGPointMake((x + 0.5) * block, (y + 0.5) * block));
        all++, n += other;
    }
    return n * 10 < all;
}

- (NSData *)look:(CVPixelBufferRef)screen in:(const bool *)changed since:(double)a error:(NSError **)error {
    uint32_t ms = (uint32_t)(a * 1000);
    [self compare:screen at:ms];
    // Whom Vision saw once it may overlook the next time. Nobody left while their picture stays.
    NSData *known = faces.copy;
    const CGRect *old = known.bytes;
    faces.length = 0;
    for (size_t i = 0; i < known.length / sizeof *old; i++) if ([self since:old[i] in:screen] < ms) [faces appendBytes:&old[i] length:sizeof *old];
    [self photos:screen in:changed];
    CVBufferPropagateAttachments(screen, sheet);
    for (size_t look = 0; look < sizeof LOOKS / sizeof *LOOKS; look++) {
        NSData *these = clippings[LOOKS[look].kind];
        const Clipping *all = these.bytes;
        int n = (int)(these.length / sizeof *all), across = LOOKS[look].across, each = across * across;
        NSMutableData *without = clippings[LOOKS[look].kind] = NSMutableData.new;
        for (int from = 0; from < n; from += each) @autoreleasepool {
            int count = MIN(n - from, each);
            CVPixelBufferLockBaseAddress(sheet, 0);
            clear(sheet);
            for (int i = 0; i < count; i++) paste(screen, all[from + i], sheet, place(i, across));
            CVPixelBufferUnlockBaseAddress(sheet, 0);
            if (![[[VNImageRequestHandler alloc] initWithCVPixelBuffer:sheet options:@{}] performRequests:@[ find ] error:error]) return nil;
            bool seen[count];
            memset(seen, 0, count);
            for (VNFaceObservation *o in find.results) {
                // Vision counts from the bottom.
                CGRect b = CGRectMake(o.boundingBox.origin.x * SHEET, (1 - CGRectGetMaxY(o.boundingBox)) * SHEET, o.boundingBox.size.width * SHEET, o.boundingBox.size.height * SHEET);
                int i = (int)(CGRectGetMidX(b) * across / SHEET) + (int)(CGRectGetMidY(b) * across / SHEET) * across;
                if (i >= count) continue;
                seen[i] = true;
                CGRect at = place(i, across);
                Clipping c = all[from + i];
                double k = c.side / at.size.width;
                CGRect face = CGRectMake(c.x + (b.origin.x - at.origin.x) * k, c.y + (b.origin.y - at.origin.y) * k, b.size.width * k, b.size.height * k);
                add(faces, c.profile ? middle(c) : face);
            }
            for (int i = 0; i < count; i++) if (!seen[i]) [without appendBytes:&all[from + i] length:sizeof *all];
        }
    }
    for (int i = 0; i < 3; i++) clippings[i].length = 0;

    float w = CVPixelBufferGetWidth(screen), h = CVPixelBufferGetHeight(screen);
    NSMutableData *out = NSMutableData.new;
    void (^put)(CGRect, uint32_t) = ^(CGRect f, uint32_t from) {
        Row r = { .x = f.origin.x / w, .y = f.origin.y / h, .w = f.size.width / w, .h = f.size.height / h, .from = from };
        [out appendBytes:&r length:sizeof r];
    };
    const CGRect *all = faces.bytes;
    for (size_t i = 0; i < faces.length / sizeof *all; i++) put(all[i], [self since:all[i] in:screen]);
    NSMutableData *still = NSMutableData.new;
    void (^ask)(CGRect, uint32_t) = ^(CGRect at, uint32_t seen) {
        if ([self turned:around(at) since:ms in:screen]) put(at, LEFT);
        if ([self finds:at]) return;
        // `Search` passes on only what lies in rows that changed.
        if (changed[(int)CGRectGetMidY(at) / BAND] && [self turned:around(at) since:seen + 1 in:screen] && [self bare:around(at) in:screen]) put(at, BARE);
        else [still appendBytes:&(Missed){ at, seen } length:sizeof(Missed)];
    };
    for (size_t i = 0; i < known.length / sizeof *old; i++) ask(old[i], looked);
    const Missed *m = missed.bytes;
    for (size_t i = 0; i < missed.length / sizeof *m; i++) ask(m[i].at, m[i].seen);
    missed = still;
    looked = ms;
    return out;
}

@end

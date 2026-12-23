// What is around Bloodshot's own windows: the screens, the pointer, the room on the disk.
#define Style MacStyle // MacTypes.h has a `Style` of its own
#import <AppKit/AppKit.h>
#undef Style
#import <sys/mount.h>
#include "lens.h"

size_t lens_screens(Screen *out, size_t cap) {
    NSArray<NSScreen *> *all = NSScreen.screens; // the main display comes first
    size_t n = MIN(cap, all.count);
    for (size_t i = 0; i < n; i++) {
        NSRect f = all[i].frame, v = all[i].visibleFrame;
        double top = NSMaxY(all[0].frame); // AppKit counts up from the bottom of the main display
        out[i] = (Screen){.id = [all[i].deviceDescription[@"NSScreenNumber"] unsignedIntValue],
                          .x = f.origin.x, .y = top - NSMaxY(f), .w = f.size.width, .h = f.size.height,
                          .free_x = v.origin.x, .free_y = top - NSMaxY(v), .free_w = v.size.width, .free_h = v.size.height};
    }
    return n;
}

void lens_pointer(float *out, size_t n) {
    CGEventRef e = CGEventCreate(NULL);
    CGPoint p = CGEventGetLocation(e);
    CFRelease(e);
    out[0] = p.x, out[1] = p.y;
}

uint64_t lens_space(void) {
    struct statfs s;
    return statfs(NSHomeDirectory().fileSystemRepresentation, &s) == 0 ? (uint64_t)s.f_bavail * s.f_bsize : 0;
}

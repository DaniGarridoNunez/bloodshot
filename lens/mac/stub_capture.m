// Placeholders for the capture half, so the app links before it exists.
#include "lens.h"
#include <string.h>

void lens_boot(void) {}
static char why[1024];
void lens_fail(const char *text) { @synchronized (@"lens") { strlcpy(why, text, sizeof why); } }
size_t lens_error(uint8_t *out, size_t cap) {
    @synchronized (@"lens") {
        size_t n = strlen(why) < cap ? strlen(why) : cap;
        memcpy(out, why, n);
        return n;
    }
}
uint32_t lens_allowed(uint32_t what) { return 0; }
void lens_ask(uint32_t what) {}
void lens_scan(void) {}
uint64_t lens_scan_gen(void) { return 0; }
size_t lens_targets(Target *out, size_t cap) { return 0; }
size_t lens_devices(uint32_t what, Device *out, size_t cap) { return 0; }
void lens_cam_open(Bytes id, size_t n) {}
void lens_cam_close(void) {}
uint64_t lens_cam_frame(const Bubble *b) { return 0; }
void lens_mic_open(Bytes id, size_t n) {}
void lens_mic_close(void) {}
float lens_mic_level(void) { return 0; }
void lens_rec_start(const Capture *c, Bytes dir, size_t n) {}
void lens_rec_pause(bool on) {}
void lens_rec_stop(void) {}
void lens_rec_cancel(void) {}
void lens_rec(Rec *out) { memset(out, 0, sizeof *out); }
size_t lens_rec_events(uint64_t from, Event *out, size_t cap) { return 0; }
void lens_tray(uint32_t state, uint32_t seconds) {}
uint32_t lens_tray_took(void) { return 0; }

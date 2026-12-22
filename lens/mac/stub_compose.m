// Placeholders for the compositing half, so the app links before it exists.
#include "lens.h"
#include <string.h>

void lens_open(Bytes dir, size_t n, float scale, double cam_start) {}
void lens_close(void) {}
void lens_cut(const Cut *cuts, size_t n, float system, float mic) {}
void lens_frames(const Frame *frames, size_t n, uint32_t fps) {}
void lens_style(const Style *s) {}
void lens_backdrop(Bytes path, size_t n) {}
void lens_play(bool on) {}
void lens_seek(double at) {}
void lens_player(Play *out) { memset(out, 0, sizeof *out); }
uint64_t lens_preview(uint32_t w, uint32_t h) { return 0; }
void lens_strip(uint32_t n, uint32_t w, uint32_t h) {}
int32_t lens_strip_take(uint8_t *rgba, size_t cap) { return -1; }
bool lens_wave(uint32_t track, float *out, size_t n) { return false; }
void lens_export(const Export *e, Bytes path, size_t n) {}
void lens_export_cancel(void) {}
void lens_job(Job *out) { memset(out, 0, sizeof *out); }
bool lens_still(double at, uint32_t w, uint32_t h, Bytes path, size_t n) { return false; }

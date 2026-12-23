// The C side of `lens.Host`. What each call means is written once, in `lens/lens.blood`.
#pragma once
#include "lens_abi.h"

typedef const uint8_t *Bytes;

void lens_boot(void);
size_t lens_error(uint8_t *out, size_t cap);
// Sets what `lens_error` answers. UTF-8, any thread.
void lens_fail(const char *why);

uint32_t lens_allowed(uint32_t what);
void lens_ask(uint32_t what);

size_t lens_screens(Screen *out, size_t cap);
void lens_pointer(float *out, size_t n);
uint64_t lens_space(void);
bool lens_trash(Bytes path, size_t n);

void lens_scan(void);
uint64_t lens_scan_gen(void);
size_t lens_targets(Target *out, size_t cap);
size_t lens_devices(uint32_t what, Device *out, size_t cap);

void lens_cam_open(Bytes id, size_t n);
void lens_cam_close(void);
uint64_t lens_cam_frame(const Bubble *b);
void lens_mic_open(Bytes id, size_t n);
void lens_mic_close(void);
float lens_mic_level(void);
uint32_t lens_state(uint32_t what);

void lens_knock(void);
uint32_t lens_knocked(void);
void lens_rec_start(const Capture *c, Bytes dir, size_t n);
void lens_rec_pause(bool on);
void lens_rec_stop(void);
void lens_rec_cancel(void);
void lens_rec_mark(void);
void lens_rec(Rec *out);
size_t lens_rec_events(uint64_t from, Event *out, size_t cap);
double lens_film_seconds(Bytes path, size_t n);

void lens_open(Bytes dir, size_t n, float scale, double cam_start, bool system, bool mic);
void lens_close(void);
void lens_cut(const Cut *cuts, size_t n, float system, float mic);
void lens_bring(Bytes from, size_t n, Bytes to, size_t m);
void lens_brought(Job *out);
void lens_music(Bytes path, size_t n, float level);
void lens_song(Job *out);
double lens_song_seconds(void);
void lens_overs(const Over *list, size_t n);
void lens_speak(uint32_t n, double at, double end);
void lens_hush(void);
void lens_spoken(Spoken *out);
size_t lens_over_wave(uint32_t n, float *out, size_t cap);
void lens_frames(const Frame *frames, size_t n, uint32_t fps);
void lens_clicks(const double *at, size_t n);
void lens_clean(bool on);
void lens_cleaned(Job *out);
void lens_matte(Job *out);
size_t lens_faces(uint64_t from, Face *out, size_t cap);
void lens_faced(Job *out);
void lens_style(const Style *s);
void lens_backdrop(Bytes path, size_t n);
void lens_veils(const Veil *list, size_t n);
void lens_labels(const Text *list, size_t n, const Beat *beats, size_t m, Bytes words, size_t bytes);
void lens_lettering(const CaptionStyle *s);
bool lens_caption(double at, float aspect, float *box, size_t n);
void lens_callouts(const Callout *list, size_t n, Bytes words, size_t bytes);
void lens_letters(Bytes words, size_t n, float wide, Caret *carets, size_t cap, Block *out);

void lens_play(float rate);
void lens_seek(double at);
void lens_player(Play *out);
uint64_t lens_preview(uint32_t w, uint32_t h);
uint64_t lens_whole(uint32_t w, uint32_t h, const Veil *veils, size_t n);
size_t lens_edges(Edge *out, size_t cap);

void lens_strip(uint32_t n, uint32_t w, uint32_t h);
int32_t lens_strip_take(uint8_t *rgba, size_t cap);
void lens_portraits(double at, const Style *styles, size_t n, uint32_t w, uint32_t h);
int32_t lens_portrait_take(uint8_t *rgba, size_t cap);
bool lens_wave(uint32_t track, float *out, size_t n);
bool lens_picture(Bytes path, size_t n, uint32_t w, uint32_t h, uint8_t *rgba, size_t cap);
bool lens_scene(const Style *s, uint32_t w, uint32_t h, uint8_t *rgba, size_t cap);
void lens_walls(uint32_t w, uint32_t h);
int32_t lens_wall_take(uint8_t *rgba, size_t cap);
size_t lens_wall(uint32_t i, uint8_t *out, size_t cap);

void lens_export(const Export *e, Bytes bench, size_t n);
void lens_export_to(Bytes path, size_t n, bool over);
size_t lens_export_path(uint8_t *out, size_t cap);
void lens_export_cancel(void);
void lens_job(Job *out);
void lens_still(double at, uint32_t w, uint32_t h, Bytes path, size_t n);
void lens_stilled(Job *out);
void lens_poster(double at, uint32_t w, uint32_t h, Bytes dir, size_t n);

void lens_hear(Bytes dir, size_t n, Bytes language, size_t m);
void lens_hear_stop(void);
void lens_heard(Heard *out);

void lens_search(Bytes dir, size_t n);
void lens_search_stop(void);
void lens_searched(Found *out);
void lens_search_take(Glance *glances, size_t ng, Row *rows, size_t nr, uint8_t *letters, size_t nl, float *ends, size_t ne);
void lens_join(const Join *j, Bytes first, size_t n, Bytes second, size_t m);
void lens_join_stop(void);
void lens_joined(Job *out);
size_t lens_join_dir(uint8_t *out, size_t cap);
bool lens_swap(Bytes made, size_t n, Bytes dir, size_t m);
void lens_adopt(Bytes path, size_t n, Bytes near, size_t m);
void lens_adopt_stop(void);
void lens_adopted(Adopted *out);
size_t lens_adopt_dir(uint8_t *out, size_t cap);

void lens_share(Bytes path, size_t n);
void lens_tray(uint32_t state, uint32_t seconds);
uint32_t lens_tray_took(void);
size_t lens_tray_file(uint8_t *out, size_t cap);
bool lens_right_click(float *at, size_t n);

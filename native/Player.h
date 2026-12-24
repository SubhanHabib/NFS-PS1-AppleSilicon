#pragma once
#include <string.h>
#include <stdint.h>
#include <stddef.h>
// All calls belong to a single serial game queue. Pixels remain valid until next step.
typedef void (*PSAudio)(const int16_t *stereo, size_t frames);
int ps_start(const char *module, const char *cue, const char *saveDirectory, PSAudio audio);
// 1 if the module runs with an analog DualShock, 0 for a digital pad.
static inline int ps_module_dualshock(const char *module) { return module && (!strcmp(module, "high-stakes") || !strcmp(module, "porsche-unleashed")); }
void ps_set_sticks(int16_t lx, int16_t ly, int16_t rx, int16_t ry);
int ps_frame(uint16_t buttons);
// Same as ps_frame. skipVideo asks the core to skip drawing this frame (game logic and
// sound still run) so a late game loop can catch up without slowing the game.
int ps_frame_ex(uint16_t buttons, int skipVideo);
double ps_fps(void);
unsigned ps_skipped_frames(void);
// 1 shows the original resolution, 2 draws at 2x. 3 and 4 need Metal: the CPU renderer stays at 2x.
void ps_set_render_scale(int scale);
uint64_t ps_video_serial(void);
unsigned ps_sample_grid(void);
const uint32_t *ps_pixels(void);
unsigned ps_width(void);
unsigned ps_height(void);
const char *ps_error(void);
void ps_end(void);
void ps_audio_start(void);
void ps_audio_feed(const int16_t *,size_t);
void ps_audio_stop(void);
void ps_audio_pause(int pause);
void ps_audio_restart(void);
int ps_audio_level(void);
typedef struct { uint64_t fed, played, dropped, underruns, gapFrames; int level; double ratio; } PSAudioStats;
void ps_audio_stats(PSAudioStats *stats);
#include <TargetConditionals.h>
#if TARGET_OS_SIMULATOR
void ps_test_audio(const char *path);
#endif
void ps_test_reset(void);
int ps_test_finished(void);
uint16_t ps_test_steer(unsigned frame);

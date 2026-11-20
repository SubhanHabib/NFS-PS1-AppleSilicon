#pragma once
#include <stdint.h>
#include <stddef.h>
// All calls belong to a single serial game queue. Pixels remain valid until next step.
typedef void (*PSAudio)(const int16_t *stereo, size_t frames);
int ps_start(const char *module, const char *cue, const char *saveDirectory, PSAudio audio);
void ps_set_sticks(int16_t lx, int16_t ly, int16_t rx, int16_t ry);
int ps_frame(uint16_t buttons);
void ps_set_enhanced_video(int enable);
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
#include <TargetConditionals.h>
#if TARGET_OS_SIMULATOR
void ps_test_audio(const char *path);
void ps_test_reset(void);
int ps_test_finished(void);
uint16_t ps_test_steer(unsigned frame);
#endif

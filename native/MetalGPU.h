// PS1 drawing on the GPU with Metal. GPUSwitch.c picks this or the NEON software renderer at start.
#pragma once
#include <stdint.h>

struct rearmed_cbs;
struct psx_gpu_screen;

int  metal_renderer_init(void);
void metal_renderer_finish(void);
int  metal_renderer_do_cmd_list(uint32_t *list, int count, uint32_t *ex_regs,
                                int *cycles_sum, int *cycles_last, int *last_cmd);
void metal_renderer_sync_ecmds(uint32_t *ecmds);
void metal_renderer_update_caches(int x, int y, int w, int h, int state_changed);
void metal_renderer_flush_queues(void);
void metal_renderer_set_interlace(int enable, int is_odd);
void metal_renderer_notify_screen_change(const struct psx_gpu_screen *screen);
void metal_renderer_set_config(const struct rearmed_cbs *cbs);

// Hooks the core calls through GPUSwitch.c.
void metal_vram_copy(const uint32_t *params, const uint32_t *ex_regs);
void metal_vram_read(int x, int y, int w, int h);      // GPU VRAM -> gpu.vram
void metal_scanout_native(int y, int h);              // display rows -> gpu.vram (no 2x)
int  metal_frame_pending(void);  // 1 while a newer 2x screen than the one shown waits

// Drawing scale: 2 (default), 3 or 4. Call on the game's own queue, before or during a game.
void metal_set_render_scale(int scale);
int  metal_render_scale(void);
// Above 2x: the newest finished screen (XRGB), once per screen, else NULL. Valid until the next frame runs.
const uint32_t *metal_take_picture(int *w, int *h);

// Counters since start: draw calls, primitives, render passes, texture syncs,
// downloads, uploads, GPU waits, scanouts.
void metal_gpu_stats(unsigned long long out[8]);

// Checks: Metal draws beside NEON without touching gpu.vram (shadow), and
// metal_compare() counts pixels in a native rect that differ from gpu.vram
// (mask bit ignored). out, if set, gets Metal's pixels (w*h, 15-bit).
void metal_set_shadow(int on);
long metal_compare(int x, int y, int w, int h, uint16_t *out);

// Backend choice, read when the GPU starts (ps_start). 1 = Metal, 0 = NEON software.
// Without a call, NFS_PS1_GPU=metal|neon picks it, else PS1_DEFAULT_METAL.
void ps_set_gpu_backend(int metal);
int  ps_gpu_backend(void);  // 1 while Metal draws

// Picks the PS1 drawing backend when the GPU starts: Metal (GPUs on Apple chips)
// or the NEON software renderer. tools/metal_core.py renames the NEON entry points
// to neon_renderer_* and adds the renderer_vram_* hooks to gpulib.
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "gpu.h"
#include "MetalGPU.h"

#ifndef PS1_DEFAULT_METAL
#define PS1_DEFAULT_METAL 0
#endif

int  neon_renderer_init(void);
void neon_renderer_finish(void);
int  neon_renderer_do_cmd_list(uint32_t *list, int count, uint32_t *ex_regs,
                               int *cycles_sum, int *cycles_last, int *last_cmd);
void neon_renderer_sync_ecmds(uint32_t *ecmds);
void neon_renderer_update_caches(int x, int y, int w, int h, int state_changed);
void neon_renderer_flush_queues(void);
void neon_renderer_set_interlace(int enable, int is_odd);
void neon_renderer_notify_screen_change(const struct psx_gpu_screen *screen);
void neon_renderer_set_config(const struct rearmed_cbs *cbs);

static int requested = -1;  // -1: environment or default, 0: NEON, 1: Metal
static int use_metal;
// NFS_PS1_GPU=compare: NEON draws the game, Metal draws the same commands beside it,
// and each shown frame logs how many screen pixels differ (run with 2x off and
// NFS_PS1_METAL_SCALE=1). NFS_PS1_COMPARE_CSV and NFS_PS1_COMPARE_DIR add a log
// file and PPM dumps of the first frames that differ (from NFS_PS1_COMPARE_FROM).
static int shadow;
static FILE *compare_csv;
static unsigned compare_frame, compare_dumps;

void ps_set_gpu_backend(int metal) { requested = metal; }
int ps_gpu_backend(void) { return use_metal; }

static int want_metal(void)
{
  if (requested >= 0) return requested;
  const char *env = getenv("NFS_PS1_GPU");
  if (env) return !strcmp(env, "metal");
  return PS1_DEFAULT_METAL;
}

int renderer_init(void)
{
  const char *env = getenv("NFS_PS1_GPU");
  shadow = requested < 0 && env && !strcmp(env, "compare");
  metal_set_shadow(shadow);
  if (shadow) {
    shadow = metal_renderer_init() == 0;
    if (!compare_csv && getenv("NFS_PS1_COMPARE_CSV")) {
      compare_csv = fopen(getenv("NFS_PS1_COMPARE_CSV"), "w");
      if (compare_csv) fprintf(compare_csv, "frame,x,y,w,h,diff\n");
    }
    compare_frame = compare_dumps = 0;
    use_metal = 0;
    return neon_renderer_init();
  }
  use_metal = want_metal() && metal_renderer_init() == 0;
  return use_metal ? 0 : neon_renderer_init();
}

void renderer_finish(void)
{
  if (use_metal || shadow) metal_renderer_finish();
  if (!use_metal) neon_renderer_finish();
  if (compare_csv) { fclose(compare_csv); compare_csv = NULL; }
}

// NFS_PS1_COMPARE_CMDS=first:count runs those frames one command at a time and
// prints each command after which the whole of VRAM differs by a new amount.
static int step_frames(void)
{
  static int first = -2, n;
  if (first == -2) {
    const char *e = getenv("NFS_PS1_COMPARE_CMDS");
    first = -1;
    if (e && sscanf(e, "%d:%d", &first, &n) != 2) first = -1;
  }
  return first >= 0 && (int)compare_frame >= first && (int)compare_frame < first + n;
}

static int step_compare(uint32_t *list, int count, uint32_t *ex_regs,
                        int *cycles_sum, int *cycles_last, int *last_cmd)
{
  uint32_t regs[8];
  int sum = *cycles_sum, last = *cycles_last, cmd = *last_cmd, pos = 0;
  memcpy(regs, ex_regs, sizeof(regs));
  long before = metal_compare(0, 0, 1024, 512, NULL);
  while (pos < count) {
    uint32_t c = list[pos] >> 24;
    int len = 1 + cmd_lengths[c];
    if (c >= 0x48 && c < 0x60) {  // polyline: runs to the 0x5xxx5xxx word
      int step = (c & 0x10) ? 2 : 1, i = pos + 1 + 2 * step;
      while (i < count && (list[i] & 0xF000F000) != 0x50005000) i += step;
      len = i + 1 - pos;
    }
    if (pos + len > count) len = count - pos;
    metal_renderer_do_cmd_list(list + pos, len, regs, &sum, &last, &cmd);
    int done = neon_renderer_do_cmd_list(list + pos, len, ex_regs, cycles_sum, cycles_last, last_cmd);
    if (done <= 0) break;
    neon_renderer_flush_queues();
    long now = metal_compare(0, 0, 1024, 512, NULL);
    if (now != before) {
      fprintf(stderr, "STEP frame=%u diff=%+ld total=%ld cmd", compare_frame, now - before, now);
      for (int i = 0; i < done && i < 13; i++) fprintf(stderr, " %08x", list[pos + i]);
      fprintf(stderr, " e1=%08x e2=%08x e6=%08x\n", ex_regs[1], ex_regs[2], ex_regs[6]);
    }
    before = now;
    pos += done;
  }
  return pos;
}

int renderer_do_cmd_list(uint32_t *list, int count, uint32_t *ex_regs,
                         int *cycles_sum, int *cycles_last, int *last_cmd)
{
  if (use_metal) return metal_renderer_do_cmd_list(list, count, ex_regs, cycles_sum, cycles_last, last_cmd);
  if (shadow && step_frames()) return step_compare(list, count, ex_regs, cycles_sum, cycles_last, last_cmd);
  if (shadow) {
    uint32_t regs[8];
    int sum = *cycles_sum, last = *cycles_last, cmd = *last_cmd;
    memcpy(regs, ex_regs, sizeof(regs));
    metal_renderer_do_cmd_list(list, count, regs, &sum, &last, &cmd);
  }
  return neon_renderer_do_cmd_list(list, count, ex_regs, cycles_sum, cycles_last, last_cmd);
}

void renderer_sync_ecmds(uint32_t *ecmds)
{
  if (use_metal) { metal_renderer_sync_ecmds(ecmds); return; }
  if (shadow) {
    uint32_t regs[8];
    memcpy(regs, ecmds, sizeof(regs));
    metal_renderer_sync_ecmds(regs);
  }
  neon_renderer_sync_ecmds(ecmds);
}

void renderer_update_caches(int x, int y, int w, int h, int state_changed)
{
  if (use_metal || shadow) metal_renderer_update_caches(x, y, w, h, state_changed);
  if (!use_metal) neon_renderer_update_caches(x, y, w, h, state_changed);
}

void renderer_flush_queues(void)
{
  if (use_metal) metal_renderer_flush_queues();
  else neon_renderer_flush_queues();
}

void renderer_set_interlace(int enable, int is_odd)
{
  if (use_metal) metal_renderer_set_interlace(enable, is_odd);
  else neon_renderer_set_interlace(enable, is_odd);
}

void renderer_notify_screen_change(const struct psx_gpu_screen *screen)
{
  if (use_metal) metal_renderer_notify_screen_change(screen);
  else neon_renderer_notify_screen_change(screen);
}

void renderer_set_config(const struct rearmed_cbs *cbs)
{
  if (use_metal || shadow) metal_renderer_set_config(cbs);
  if (!use_metal) neon_renderer_set_config(cbs);
}

// GP0 0x80 VRAM-to-VRAM copy.
void renderer_vram_copy(struct psx_gpu *g, const uint32_t *params)
{
  if (use_metal || shadow) metal_vram_copy(params, g->ex_regs);
  if (!use_metal) do_vram_copy(g->vram, g->ex_regs, params);
}

// A CPU transfer starts. Reads, and writes that test the mask bit, need current gpu.vram.
void renderer_vram_transfer_hook(int x, int y, int w, int h, int is_read)
{
  if (use_metal && (is_read || (gpu.ex_regs[6] & 2))) metal_vram_read(x, y, w, h);
  // In shadow mode Metal must see what NEON drew before a CPU read-modify-write.
  // Nothing to do: NEON's gpu.vram is uploaded to Metal when the write finishes.
}

// The screen is shown at original size from gpu.vram.
static void dump(const char *dir, const char *name, unsigned frame, const uint16_t *px, int w, int h)
{
  char path[1024];
  snprintf(path, sizeof(path), "%s/%05u-%s.ppm", dir, frame, name);
  FILE *f = fopen(path, "wb");
  if (!f) return;
  fprintf(f, "P6\n%d %d\n255\n", w, h);
  for (int i = 0; i < w * h; i++) {
    uint16_t c = px[i];
    unsigned char rgb[3] = { (c & 31) << 3, ((c >> 5) & 31) << 3, ((c >> 10) & 31) << 3 };
    fwrite(rgb, 1, 3, f);
  }
  fclose(f);
}

static void compare_screen(void)
{
  static uint16_t mine[1024 * 512], theirs[1024 * 512];
  int x = gpu.screen.src_x, y = gpu.screen.src_y, w = gpu.screen.hres, h = gpu.screen.vres;
  compare_frame++;
  if (gpu.status & PSX_GPU_STATUS_RGB24) return;
  if (x + w > 1024) w = 1024 - x;
  if (y + h > 512) h = 512 - y;
  if (w <= 0 || h <= 0) return;
  const char *dir = getenv("NFS_PS1_COMPARE_DIR");
  const char *from = getenv("NFS_PS1_COMPARE_FROM");  // first frame to dump
  int want_dump = dir && compare_dumps < 20 && (!from || compare_frame >= (unsigned)atoi(from));
  long diff = metal_compare(x, y, w, h, want_dump ? mine : NULL);
  if (compare_csv) fprintf(compare_csv, "%u,%d,%d,%d,%d,%ld\n", compare_frame, x, y, w, h, diff);
  if (want_dump && diff > (long)w * h / 100) {
    for (int r = 0; r < h; r++) memcpy(theirs + (size_t)r * w, gpu.vram + (size_t)(y + r) * 1024 + x, (size_t)w * 2);
    dump(dir, "metal", compare_frame, mine, w, h);
    dump(dir, "neon", compare_frame, theirs, w, h);
    compare_dumps++;
  }
}

// The 2x screen shown is a frame late (MetalGPU.m): keep the display area dirty
// so gpulib shows the newest one at the next vblank, even if nothing is drawn.
int renderer_frame_pending(void)
{
  return use_metal && metal_frame_pending();
}

void renderer_scanout_hook(int src_y, int h)
{
  if (use_metal) metal_scanout_native(src_y, h);
  else if (shadow) compare_screen();
}

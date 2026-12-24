// PS1 GPU commands drawn with Metal at 2x, 3x or 4x into a scaled R16Uint copy of VRAM.
// Command parsing and cycle counts follow the NEON renderer (psx_gpu_parse.c),
// so the game sees the same GPU timing. Pixels stay on the GPU; gpu.vram is
// brought up to date only when the CPU reads VRAM or shows an original-size screen.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include "gpu.h"
#include "gpu_timing.h"
#include "plugin_lib.h"
#include "MetalGPU.h"

// Scale of the GPU copy of VRAM: 2 (default), 3 or 4 from metal_set_render_scale(), or 1
// (NFS_PS1_METAL_SCALE=1, for checks against the NEON renderer).
static int SC = 2, g_wantScale = 2;
#define VW (1024 * SC)
#define VH (512 * SC)
// Shadow mode: NEON owns gpu.vram and the screen; Metal draws the same commands
// only so metal_compare() can check its result.
static int g_shadow;

#define MSL(...) #__VA_ARGS__

static const char *kShader = MSL(
using namespace metal;

struct Vtx { short2 pos; uchar4 col; short2 uv; ushort clut; ushort tpage; uint flags; uint tw; };

struct VOut {
  float4 pos [[position]];
  float4 col [[center_no_perspective]];
  float2 uv [[center_no_perspective]];
  uint clut [[flat]];
  uint tpage [[flat]];
  uint flags [[flat]];
  uint tw [[flat]];
};

vertex VOut psxVertex(uint vid [[vertex_id]], const device Vtx *vb [[buffer(0)]]) {
  Vtx a = vb[vid];
  VOut o;
  // Drawing moves half a pixel so that pixel centres sample at whole PS1 coordinates,
  // where the PS1 (and NEON) test edges and evaluate colour and texture coordinates.
  float sh = ((a.flags >> 11) & 3u) == 0u ? 0.5 / float(S) : 0.0;
  o.pos = float4((float(a.pos.x) + sh) * (2.0 / 1024.0) - 1.0, 1.0 - (float(a.pos.y) + sh) * (2.0 / 512.0), 0.0, 1.0);
  o.col = float4(a.col);
  o.uv = float2(a.uv);
  o.clut = a.clut;
  o.tpage = a.tpage;
  o.flags = a.flags;
  o.tw = a.tw;
  return o;
}

constant int DITHER[16] = { -4, 0, -3, 1, 2, -2, 3, -1, -3, 1, -4, 0, 3, -1, 2, -2 };

static inline uint vr_at(texture2d<ushort, access::read> t, int x, int y) {
  return uint(t.read(uint2(uint(x) % uint(1024 * S), uint(y) % uint(512 * S))).r);
}

struct FOut { ushort4 c [[color(0)]]; };

fragment FOut psxDraw(VOut in [[stage_in]], ushort4 dst4 [[color(0)]],
                      texture2d<ushort, access::read> vr [[texture(0)]],
                      const device ushort *up [[buffer(0)]]) {
  FOut o;
  uint f = in.flags;
  uint mode = (f >> 11) & 3u;
  uint dst = uint(dst4.r);
  if (mode == 1u) {
    o.c = ushort4(ushort(in.tw), 0, 0, 0);
    return o;
  }
  if (mode == 3u) {
    int2 t = int2(floor(in.uv));
    t.x = clamp(t.x, 0, int(in.clut) - 1);
    t.y = max(t.y, 0);
    o.c = ushort4(up[in.tw + uint(t.y) * in.clut + uint(t.x)], 0, 0, 0);
    return o;
  }
  if (mode == 2u) {
    int2 s = int2(floor(in.uv * float(S)));
    uint v = vr_at(vr, s.x, s.y);
    if ((f & 0x200u) != 0u && (dst & 0x8000u) != 0u) discard_fragment();
    o.c = ushort4(ushort(v | (((f & 0x100u) != 0u) ? 0x8000u : 0u)), 0, 0, 0);
    return o;
  }
  int2 sp = int2(in.pos.xy);
  int3 c;
  uint stp = 0u;
  bool textured = (f & 8u) != 0u;
  if (textured) {
    // Polygons round texture coordinates to the nearest texel like NEON (0.5 phase at 1x).
    // At 2x a texel covers two pixels, so the phase halves; 0.5 would read the next texel
    // on the last pixel of a tile. Rectangles step whole texels.
    float2 uvf = in.uv + (((f & 0x20u) != 0u) ? 0.001 : 0.5 / float(S));
    int2 ti = int2(floor(uvf));
    uint tw = in.tw;
    uint mx = tw & 31u, my = (tw >> 5) & 31u, ox = (tw >> 10) & 31u, oy = (tw >> 15) & 31u;
    uint u = uint(ti.x) & 0xFFu, v = uint(ti.y) & 0xFFu;
    u = (u & ~(mx * 8u)) | ((ox & mx) * 8u);
    v = (v & ~(my * 8u)) | ((oy & my) * 8u);
    uint tp = in.tpage;
    int tx = int(tp & 15u) * 64, ty = int((tp >> 4) & 1u) * 256;
    uint cm = (tp >> 7) & 3u;
    int cx = int(in.clut & 63u) * 16, cy = int((in.clut >> 6) & 511u);
    uint t;
    if (cm == 0u) {
      uint w = vr_at(vr, (tx + int(u >> 2)) * S, (ty + int(v)) * S);
      uint idx = (w >> ((u & 3u) * 4u)) & 15u;
      t = vr_at(vr, (cx + int(idx)) * S, cy * S);
    } else if (cm == 1u) {
      uint w = vr_at(vr, (tx + int(u >> 1)) * S, (ty + int(v)) * S);
      uint idx = (w >> ((u & 1u) * 8u)) & 255u;
      t = vr_at(vr, (cx + int(idx)) * S, cy * S);
    } else {
      float2 fr = fract(uvf);
      t = vr_at(vr, (tx + int(u)) * S + int(fr.x * float(S)), (ty + int(v)) * S + int(fr.y * float(S)));
    }
    if (t == 0u) discard_fragment();
    stp = t & 0x8000u;
    int3 t8 = int3(int(t & 31u), int((t >> 5) & 31u), int((t >> 10) & 31u)) * 8;
    if ((f & 16u) != 0u) c = t8;
    else c = (t8 * int3(in.col.rgb + 0.5)) >> 7;
  } else {
    c = int3(in.col.rgb + 0.5);
  }
  if ((f & 0x80u) != 0u) c += DITHER[((sp.y / S) & 3) * 4 + ((sp.x / S) & 3)];
  c = clamp(c, 0, 255) >> 3;
  if ((f & 4u) != 0u && (!textured || stp != 0u)) {
    int3 b = int3(int(dst & 31u), int((dst >> 5) & 31u), int((dst >> 10) & 31u));
    uint bm = f & 3u;
    if (bm == 0u) c = (b + c) >> 1;
    else if (bm == 1u) c = min(b + c, 31);
    else if (bm == 2u) c = max(b - c, 0);
    else c = min(b + (c >> 2), 31);
  }
  if ((f & 0x200u) != 0u && (dst & 0x8000u) != 0u) discard_fragment();
  uint outc = uint(c.r) | (uint(c.g) << 5) | (uint(c.b) << 10) | stp | (((f & 0x100u) != 0u) ? 0x8000u : 0u);
  o.c = ushort4(ushort(outc), 0, 0, 0);
  return o;
}

kernel void psxScanout(texture2d<ushort, access::read> v [[texture(0)]],
                       device ushort *out [[buffer(0)]],
                       constant int4 &p [[buffer(1)]],
                       uint2 g [[thread_position_in_grid]]) {
  if (g.x >= 1024u || g.y >= uint(p.z)) return;
  uint x = (uint(p.x) + g.x) % uint(1024 * S);
  uint y = (uint(p.y) + g.y) % uint(512 * S);
  out[g.y * 1024u + g.x] = v.read(uint2(x, y)).r;
}

// Finished screen above 2x: XRGB pixels with the black border, straight for the display.
// p: picture x, y, width, height in VRAM. q: left and top border, screen width and height.
kernel void psxPicture(texture2d<ushort, access::read> v [[texture(0)]],
                       device uint *out [[buffer(0)]],
                       constant int4 *p [[buffer(1)]],
                       uint2 g [[thread_position_in_grid]]) {
  int4 r = p[0], q = p[1];
  int2 at = int2(g) - q.xy;
  uint c = 0u;
  if (at.x >= 0 && at.y >= 0 && at.x < r.z && at.y < r.w) {
    uint s = v.read(uint2(uint(r.x + at.x) % uint(1024 * S), uint(r.y + at.y) % uint(512 * S))).r;
    c = ((s & 31u) << 19) | ((s & 0x3E0u) << 6) | ((s >> 7) & 0xF8u);
    c |= (c >> 5) & 0x070707u;
  }
  out[g.y * uint(q.z) + g.x] = c;
}

kernel void psxDownload(texture2d<ushort, access::read> v [[texture(0)]],
                        device ushort *out [[buffer(0)]],
                        constant int4 &p [[buffer(1)]],
                        uint2 g [[thread_position_in_grid]]) {
  if (g.x >= uint(p.z) || g.y >= uint(p.w)) return;
  uint x = uint(p.x) + g.x, y = uint(p.y) + g.y;
  out[y * 1024u + x] = v.read(uint2(x * uint(S), y * uint(S))).r;
}
);

// One vertex as the shader reads it (24 bytes).
typedef struct {
  int16_t x, y;
  uint8_t r, g, b, a;
  int16_t u, v;
  uint16_t clut, tpage;
  uint32_t flags, tw;
} MVtx;
_Static_assert(sizeof(MVtx) == 24, "vertex layout");

enum {
  F_SEMI = 4, F_TEX = 8, F_RAW = 16, F_RECT = 0x20, F_DITHER = 0x80, F_MSET = 0x100, F_MCHECK = 0x200,
  M_FILL = 1 << 11, M_COPY = 2 << 11, M_UPLOAD = 3 << 11,
};

typedef struct { int x, y, r, g, b, u, v; } V;

#define CHUNK (4u << 20)
#define MAX_CHUNKS 6

static id<MTLDevice> g_dev;
static id<MTLCommandQueue> g_queue;
static id<MTLRenderPipelineState> g_pso;
static id<MTLComputePipelineState> g_csScan, g_csDown, g_csPicture;
static id<MTLTexture> g_vram, g_vramRead;
static id<MTLBuffer> g_dlBuf;
static id<MTLCommandBuffer> g_cb, g_lastCb;
static id<MTLRenderCommandEncoder> g_enc;
static MTLRenderPassDescriptor *g_rpd;
static NSMutableArray<id<MTLBuffer>> *g_vtxBufs, *g_upBufs;  // staging chunks of the current frame
// 2x screens are double-buffered: each frame draws with its own set of staging
// chunks and scans out into its own buffer, and the screen shown is the previous
// frame's, so the CPU never waits for the frame the GPU is still drawing.
static NSMutableArray<id<MTLBuffer>> *g_vtxSets[2], *g_upSets[2];
static id<MTLBuffer> g_scanBufs[2];
static id<MTLCommandBuffer> g_frameCb[2];
static int g_set, g_scanW[2], g_scanH[2], g_scanOk[2], g_scanP[2][8];
// Above 2x the core only carries a small stand-in; the player takes the real screen from here.
static const uint32_t *g_picture;
static int g_pictureW, g_pictureH;
static uint16_t g_standIn[1024 * 4];
static int g_late;     // the screen shown is older than the newest scan
static int g_gpuWork;  // GPU work was encoded since the last 2x scan
static NSUInteger g_vtxIdx, g_upIdx;
static uint8_t *g_vtxBase, *g_upBase;
static size_t g_vtxUsed, g_upUsed, g_drawStart;
static uint32_t g_pending;
// NFS_PS1_METAL_SYNC_MS=n (1 to 8): a 2x screen that finishes on the GPU within n ms is shown at once instead of one
// frame late. 0 or unset keeps the one-frame-late scanout.
static int g_syncUs;
static MTLScissorRect g_wantSc, g_encSc;
static int g_ready;

// GPU state from the E1-E6 commands.
static uint32_t g_tpage, g_texwin, g_mask;
static int g_dx1, g_dy1, g_dx2, g_dy2, g_offx, g_offy;
static int g_e1dither, g_dallow, g_dforce, g_dither;
static MTLScissorRect g_daSc;
static int g_daEmpty;

// 16x16 native tiles, one 64-bit word per tile row.
static uint64_t g_dirty[32];    // drawn in g_vram, not yet copied into g_vramRead
static uint64_t g_gpuonly[32];  // drawn by the GPU, not yet copied back to gpu.vram
static int g_anyDirty;

static unsigned long long st[8];
enum { ST_DRAWS, ST_PRIMS, ST_PASSES, ST_SYNCS, ST_DOWNLOADS, ST_UPLOADS, ST_WAITS, ST_SCANOUTS };

static inline int sext11(int v) { return ((int32_t)((uint32_t)v << 21)) >> 21; }
static inline int imin(int a, int b) { return a < b ? a : b; }
static inline int imax(int a, int b) { return a > b ? a : b; }

static inline uint64_t colmask(int t0, int t1)
{
  uint64_t hi = t1 >= 63 ? ~0ull : ((1ull << (t1 + 1)) - 1);
  return hi & ~((1ull << t0) - 1);
}

static void mark(uint64_t *bits, int x0, int y0, int x1, int y1)
{
  x0 = imax(x0, 0); y0 = imax(y0, 0); x1 = imin(x1, 1023); y1 = imin(y1, 511);
  if (x0 > x1 || y0 > y1) return;
  uint64_t m = colmask(x0 >> 4, x1 >> 4);
  for (int ty = y0 >> 4; ty <= (y1 >> 4); ty++) bits[ty] |= m;
}

static void mark_drawn(int x0, int y0, int x1, int y1)
{
  mark(g_dirty, x0, y0, x1, y1);
  mark(g_gpuonly, x0, y0, x1, y1);
  g_anyDirty = 1;
}

static int test(const uint64_t *bits, int x0, int y0, int x1, int y1)
{
  x0 = imax(x0, 0); y0 = imax(y0, 0); x1 = imin(x1, 1023); y1 = imin(y1, 511);
  if (x0 > x1 || y0 > y1) return 0;
  uint64_t m = colmask(x0 >> 4, x1 >> 4);
  for (int ty = y0 >> 4; ty <= (y1 >> 4); ty++)
    if (bits[ty] & m) return 1;
  return 0;
}

// Same as test(), with VRAM wrapping at 1024x512.
static int test_wrap(const uint64_t *bits, int x0, int y0, int x1, int y1)
{
  if (x1 > 1023) return test_wrap(bits, x0, y0, 1023, y1) || test_wrap(bits, 0, y0, x1 - 1024, y1);
  if (y1 > 511) return test(bits, x0, y0, x1, 511) || test(bits, x0, 0, x1, y1 - 512);
  return test(bits, x0, y0, x1, y1);
}

// ---- command buffers, passes and draws ----

static void ensure_cb(void)
{
  if (!g_cb) {
    g_cb = [g_queue commandBufferWithUnretainedReferences];
    g_gpuWork = 1;
  }
}

static void flush_draw(void)
{
  if (!g_pending) return;
  [g_enc setVertexBuffer:g_vtxBufs[g_vtxIdx] offset:g_drawStart atIndex:0];
  [g_enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:g_pending];
  g_drawStart += (size_t)g_pending * sizeof(MVtx);
  g_pending = 0;
  st[ST_DRAWS]++;
}

static void ensure_pass(void)
{
  if (g_enc) return;
  ensure_cb();
  g_enc = [g_cb renderCommandEncoderWithDescriptor:g_rpd];
  [g_enc setRenderPipelineState:g_pso];
  [g_enc setFragmentTexture:g_vramRead atIndex:0];
  [g_enc setFragmentBuffer:g_upBufs[g_upIdx] offset:0 atIndex:0];
  [g_enc setScissorRect:g_wantSc];
  g_encSc = g_wantSc;
  g_drawStart = g_vtxUsed;
  st[ST_PASSES]++;
}

static void end_pass(void)
{
  if (!g_enc) return;
  flush_draw();
  [g_enc endEncoding];
  g_enc = nil;
}

static void commit(void)
{
  end_pass();
  if (g_cb) {
    [g_cb commit];
    g_lastCb = g_cb;
    g_cb = nil;
  }
}

static void reset_arenas(void)
{
  g_vtxIdx = g_upIdx = 0;
  g_vtxUsed = g_upUsed = g_drawStart = 0;
  g_vtxBase = (uint8_t *)g_vtxBufs[0].contents;
  g_upBase = (uint8_t *)g_upBufs[0].contents;
}

// Wait for all GPU work. Every staging buffer is free afterwards.
static void wait_all(void)
{
  commit();
  if (g_lastCb) {
    [g_lastCb waitUntilCompleted];
    g_lastCb = nil;
  }
  g_frameCb[0] = g_frameCb[1] = nil;
  reset_arenas();
  st[ST_WAITS]++;
}

// Called before an operation starts writing staging data, never in the middle of one.
static void maybe_recycle(void)
{
  if (g_vtxIdx + 1 >= MAX_CHUNKS || g_upIdx + 1 >= MAX_CHUNKS) wait_all();
}

static id<MTLBuffer> chunk(NSMutableArray<id<MTLBuffer>> *list, NSUInteger i)
{
  while (list.count <= i)
    [list addObject:[g_dev newBufferWithLength:CHUNK options:MTLResourceStorageModeShared | MTLResourceCPUCacheModeWriteCombined]];
  return list[i];
}

static MVtx *vtx_alloc(uint32_t n)
{
  size_t bytes = (size_t)n * sizeof(MVtx);
  ensure_pass();
  if (g_vtxUsed + bytes > CHUNK) {
    flush_draw();
    g_vtxIdx++;
    g_vtxBase = (uint8_t *)chunk(g_vtxBufs, g_vtxIdx).contents;
    g_vtxUsed = g_drawStart = 0;
  }
  MVtx *p = (MVtx *)(g_vtxBase + g_vtxUsed);
  g_vtxUsed += bytes;
  g_pending += n;
  return p;
}

// Staging space for CPU-to-VRAM uploads; returns the index (in 16-bit words) inside the bound buffer.
static uint32_t up_alloc(size_t words, uint16_t **out)
{
  size_t bytes = (words * 2 + 15) & ~(size_t)15;
  ensure_pass();
  if (g_upUsed + bytes > CHUNK) {
    flush_draw();
    g_upIdx++;
    id<MTLBuffer> b = chunk(g_upBufs, g_upIdx);
    g_upBase = (uint8_t *)b.contents;
    g_upUsed = 0;
    [g_enc setFragmentBuffer:b offset:0 atIndex:0];
  }
  uint32_t idx = (uint32_t)(g_upUsed / 2);
  *out = (uint16_t *)(g_upBase + g_upUsed);
  g_upUsed += bytes;
  return idx;
}

static void set_scissor(MTLScissorRect r)
{
  g_wantSc = r;
  if (g_enc && (r.x != g_encSc.x || r.y != g_encSc.y || r.width != g_encSc.width || r.height != g_encSc.height)) {
    flush_draw();
    [g_enc setScissorRect:r];
    g_encSc = r;
  }
}

#define kFull ((MTLScissorRect){ 0, 0, (NSUInteger)VW, (NSUInteger)VH })

static void update_draw_area(void)
{
  int x1 = g_dx1, y1 = g_dy1, x2 = imin(g_dx2, 1023), y2 = imin(g_dy2, 511);
  g_daEmpty = x1 > x2 || y1 > y2;
  if (!g_daEmpty)
    g_daSc = (MTLScissorRect){ (NSUInteger)x1 * SC, (NSUInteger)y1 * SC,
                               (NSUInteger)(x2 - x1 + 1) * SC, (NSUInteger)(y2 - y1 + 1) * SC };
}

// Copy every dirty tile from g_vram into g_vramRead, so later draws can sample it.
static void do_sync(void)
{
  end_pass();
  ensure_cb();
  id<MTLBlitCommandEncoder> blit = [g_cb blitCommandEncoder];
  int ty = 0;
  while (ty < 32) {
    uint64_t b = g_dirty[ty];
    if (!b) { ty++; continue; }
    int t0 = ty;
    while (ty + 1 < 32 && g_dirty[ty + 1] == b) ty++;
    int lo = __builtin_ctzll(b), hi = 63 - __builtin_clzll(b);
    MTLOrigin o = MTLOriginMake((NSUInteger)lo * 16 * SC, (NSUInteger)t0 * 16 * SC, 0);
    MTLSize sz = MTLSizeMake((NSUInteger)(hi - lo + 1) * 16 * SC, (NSUInteger)(ty - t0 + 1) * 16 * SC, 1);
    [blit copyFromTexture:g_vram sourceSlice:0 sourceLevel:0 sourceOrigin:o sourceSize:sz
                toTexture:g_vramRead destinationSlice:0 destinationLevel:0 destinationOrigin:o];
    ty++;
  }
  [blit endEncoding];
  memset(g_dirty, 0, sizeof(g_dirty));
  g_anyDirty = 0;
  st[ST_SYNCS]++;
  // Let the GPU start on what is queued so far.
  commit();
}

static inline void sync_if_dirty(int x0, int y0, int x1, int y1)
{
  if (g_anyDirty && test_wrap(g_dirty, x0, y0, x1, y1)) do_sync();
}

// A textured primitive is about to sample this footprint.
static void tex_footprint(uint32_t tpage, uint32_t clut, int umin, int umax, int vmin, int vmax)
{
  if (!g_anyDirty) return;
  int tx = (tpage & 15) * 64, ty = ((tpage >> 4) & 1) * 256, cm = (tpage >> 7) & 3;
  if (g_texwin & 0x1F) { umin = 0; umax = 255; }
  if (g_texwin & 0x3E0) { vmin = 0; vmax = 255; }
  if (umin < 0 || umax > 255) { umin = 0; umax = 255; }
  if (vmin < 0 || vmax > 255) { vmin = 0; vmax = 255; }
  int x0, x1;
  if (cm == 0) { x0 = tx + (umin >> 2); x1 = tx + (umax >> 2); }
  else if (cm == 1) { x0 = tx + (umin >> 1); x1 = tx + (umax >> 1); }
  else { x0 = tx + umin; x1 = tx + umax; }
  int need = test_wrap(g_dirty, x0, ty + vmin, x1, ty + vmax);
  if (!need && cm < 2) {
    int cx = (clut & 63) * 16, cy = (clut >> 6) & 511;
    need = test_wrap(g_dirty, cx, cy, cx + (cm ? 255 : 15), cy);
  }
  if (need) do_sync();
}

static inline void put(MVtx *o, const V *a, uint32_t clut, uint32_t tpage, uint32_t flags, uint32_t tw)
{
  o->x = (int16_t)a->x; o->y = (int16_t)a->y;
  o->r = (uint8_t)a->r; o->g = (uint8_t)a->g; o->b = (uint8_t)a->b; o->a = 0;
  o->u = (int16_t)a->u; o->v = (int16_t)a->v;
  o->clut = (uint16_t)clut; o->tpage = (uint16_t)tpage;
  o->flags = flags; o->tw = tw;
}

static void emit_tri(const V *a, const V *b, const V *c, uint32_t clut, uint32_t tpage, uint32_t flags, uint32_t tw)
{
  MVtx *o = vtx_alloc(3);
  put(o, a, clut, tpage, flags, tw);
  put(o + 1, b, clut, tpage, flags, tw);
  put(o + 2, c, clut, tpage, flags, tw);
  st[ST_PRIMS]++;
}

// Axis-aligned rectangle from (x0,y0) to (x1,y1) exclusive, with uv at the corners.
static void emit_rect(int x0, int y0, int x1, int y1, int u0, int v0, int u1, int v1,
                      int r, int g, int b, uint32_t clut, uint32_t tpage, uint32_t flags, uint32_t tw)
{
  V a = { x0, y0, r, g, b, u0, v0 }, bb = { x1, y0, r, g, b, u1, v0 };
  V c = { x0, y1, r, g, b, u0, v1 }, d = { x1, y1, r, g, b, u1, v1 };
  MVtx *o = vtx_alloc(6);
  put(o, &a, clut, tpage, flags, tw);
  put(o + 1, &bb, clut, tpage, flags, tw);
  put(o + 2, &c, clut, tpage, flags, tw);
  put(o + 3, &bb, clut, tpage, flags, tw);
  put(o + 4, &c, clut, tpage, flags, tw);
  put(o + 5, &d, clut, tpage, flags, tw);
  st[ST_PRIMS]++;
}

static inline uint32_t mask_flags(void)
{
  return ((g_mask & 1) ? F_MSET : 0) | ((g_mask & 2) ? F_MCHECK : 0);
}

// ---- primitives ----

static void draw_tri(V *p0, V *p1, V *p2, uint32_t cmd, uint32_t clut)
{
  V v[3] = { *p0, *p1, *p2 };
  int area = (v[1].x - v[0].x) * (v[2].y - v[0].y) - (v[2].x - v[0].x) * (v[1].y - v[0].y);
  if (area == 0) return;
  int xmin = imin(v[0].x, imin(v[1].x, v[2].x)), xmax = imax(v[0].x, imax(v[1].x, v[2].x));
  int ymin = imin(v[0].y, imin(v[1].y, v[2].y)), ymax = imax(v[0].y, imax(v[1].y, v[2].y));
  if (ymax - ymin >= 512 || xmax - xmin >= 1024) return;
  int ox = sext11(xmin + g_offx) - xmin, oy = sext11(ymin + g_offy) - ymin;
  for (int i = 0; i < 3; i++) { v[i].x += ox; v[i].y += oy; }
  xmin += ox; xmax += ox; ymin += oy; ymax += oy;
  if (g_daEmpty || xmax <= g_dx1 || xmin > g_dx2 || ymax <= g_dy1 || ymin > g_dy2) return;

  int tex = (cmd & 4) != 0, raw = (cmd & 1) != 0, gour = (cmd & 0x10) != 0;
  uint32_t f = ((g_tpage >> 5) & 3) | mask_flags();
  if (cmd & 2) f |= F_SEMI;
  if (tex) {
    f |= F_TEX;
    if (raw) f |= F_RAW;
    int umin = imin(v[0].u, imin(v[1].u, v[2].u)), umax = imax(v[0].u, imax(v[1].u, v[2].u));
    int vmin = imin(v[0].v, imin(v[1].v, v[2].v)), vmax = imax(v[0].v, imax(v[1].v, v[2].v));
    tex_footprint(g_tpage, clut, umin, umax, vmin, vmax);
  }
  if (g_dither && (gour || (tex && !raw))) f |= F_DITHER;
  set_scissor(g_daSc);
  emit_tri(&v[0], &v[1], &v[2], clut, g_tpage & 0x1FF, f, g_texwin);
  mark_drawn(imax(xmin, g_dx1), imax(ymin, g_dy1), imin(xmax, g_dx2), imin(ymax, g_dy2));
}

static void draw_poly(const uint32_t *list, uint32_t cmd)
{
  int quad = (cmd & 8) != 0, tex = (cmd & 4) != 0, gour = (cmd & 0x10) != 0;
  int nv = quad ? 4 : 3, w = 1;
  uint32_t col0 = list[0], clut = 0, tpage = 0;
  V v[4];
  for (int i = 0; i < nv; i++) {
    uint32_t c = (gour && i > 0) ? list[w++] : col0;
    uint32_t xy = list[w++];
    v[i].x = sext11(xy & 0xFFFF);
    v[i].y = sext11(xy >> 16);
    v[i].r = c & 0xFF; v[i].g = (c >> 8) & 0xFF; v[i].b = (c >> 16) & 0xFF;
    v[i].u = v[i].v = 0;
    if (tex) {
      uint32_t uv = list[w++];
      v[i].u = uv & 0xFF;
      v[i].v = (uv >> 8) & 0xFF;
      if (i == 0) clut = uv >> 16;
      if (i == 1) tpage = uv >> 16;
    }
  }
  if (tex) g_tpage = (g_tpage & ~0x1FFu) | (tpage & 0x1FF);
  draw_tri(&v[0], &v[1], &v[2], cmd, clut);
  if (quad) draw_tri(&v[1], &v[2], &v[3], cmd, clut);
}

static void draw_line(V a, V b, uint32_t cmd)
{
  int dx = abs(b.x - a.x), dy = abs(b.y - a.y);
  if (dx >= 1024 || dy >= 512 || g_daEmpty) return;
  int xmin = imin(a.x, b.x), xmax = imax(a.x, b.x), ymin = imin(a.y, b.y), ymax = imax(a.y, b.y);
  if (xmax < g_dx1 || xmin > g_dx2 || ymax < g_dy1 || ymin > g_dy2) return;
  uint32_t f = ((g_tpage >> 5) & 3) | mask_flags();
  if (cmd & 2) f |= F_SEMI;
  if (g_dither && (cmd & 0x10)) f |= F_DITHER;
  V q[4];
  if (dx >= dy) {
    if (a.x > b.x) { V t = a; a = b; b = t; }
    q[0] = a; q[1] = b; q[1].x += 1;
    q[2] = a; q[2].y += 1; q[3] = b; q[3].x += 1; q[3].y += 1;
  } else {
    if (a.y > b.y) { V t = a; a = b; b = t; }
    q[0] = a; q[1] = a; q[1].x += 1;
    q[2] = b; q[2].y += 1; q[3] = b; q[3].x += 1; q[3].y += 1;
  }
  set_scissor(g_daSc);
  MVtx *o = vtx_alloc(6);
  put(o, &q[0], 0, 0, f, 0); put(o + 1, &q[1], 0, 0, f, 0); put(o + 2, &q[2], 0, 0, f, 0);
  put(o + 3, &q[1], 0, 0, f, 0); put(o + 4, &q[2], 0, 0, f, 0); put(o + 5, &q[3], 0, 0, f, 0);
  st[ST_PRIMS]++;
  mark_drawn(imax(xmin, g_dx1), imax(ymin, g_dy1), imin(xmax, g_dx2), imin(ymax, g_dy2));
}

// Rectangle (sprite). w,h return the size left after clipping, as NEON reports it for timing.
static void draw_sprite(int x, int y, int *w, int *h, int u, int v, uint32_t cmd, uint32_t color, uint32_t clut)
{
  int x2 = x + *w - 1, y2 = y + *h - 1;
  int cx0 = imax(x, g_dx1), cy0 = imax(y, g_dy1), cx1 = imin(x2, g_dx2), cy1 = imin(y2, g_dy2);
  if (g_daEmpty || cx1 < cx0 || cy1 < cy0 || *w <= 0 || *h <= 0) { *w = *h = 0; return; }
  int sw = *w, sh = *h;
  *w = cx1 - cx0 + 1;
  *h = cy1 - cy0 + 1;
  int tex = (cmd & 4) != 0;
  uint32_t f = ((g_tpage >> 5) & 3) | mask_flags() | F_RECT;
  if (cmd & 2) f |= F_SEMI;
  int u0 = u, u1 = u + sw, v0 = v, v1 = v + sh;
  if (tex) {
    f |= F_TEX;
    if (cmd & 1) f |= F_RAW;
    if (g_tpage & 0x1000) { u0 = u + 1; u1 = u + 1 - sw; }
    if (g_tpage & 0x2000) { v0 = v + 1; v1 = v + 1 - sh; }
    int umin = imin(u0, u1), umax = imax(u0, u1) - 1, vmin = imin(v0, v1), vmax = imax(v0, v1) - 1;
    tex_footprint(g_tpage, clut, umin, umax, vmin, vmax);
  }
  set_scissor(g_daSc);
  emit_rect(x, y, x + sw, y + sh, u0, v0, u1, v1, color & 0xFF, (color >> 8) & 0xFF, (color >> 16) & 0xFF,
            clut, g_tpage & 0x1FF, f, g_texwin);
  mark_drawn(cx0, cy0, cx1, cy1);
}

static void textured_sprite(const uint32_t *list, int w, int h, uint32_t *sum, uint32_t *cyc)
{
  int x = sext11(list[1] + g_offx), y = sext11((list[1] >> 16) + g_offy);
  draw_sprite(x, y, &w, &h, list[2] & 0xFF, (list[2] >> 8) & 0xFF, list[0] >> 24, list[0], list[2] >> 16);
  gput_sum(*sum, *cyc, gput_sprite(w, h));
}

static void do_fill(int x, int y, int w, int h, uint32_t col)
{
  x &= 0x3F0; y &= 0x1FF;
  w = ((w & 0x3FF) + 15) & ~15;
  h &= 0x1FF;
  if (!w || !h) return;
  uint32_t c15 = ((col >> 3) & 0x1F) | (((col >> 11) & 0x1F) << 5) | (((col >> 19) & 0x1F) << 10);
  set_scissor(kFull);
  int xs[2][2] = { { x, imin(x + w, 1024) }, { 0, x + w - 1024 } };
  int ys[2][2] = { { y, imin(y + h, 512) }, { 0, y + h - 512 } };
  for (int i = 0; i < 2; i++)
    for (int j = 0; j < 2; j++) {
      int x0 = xs[i][0], x1 = xs[i][1], y0 = ys[j][0], y1 = ys[j][1];
      if (x1 <= x0 || y1 <= y0) continue;
      emit_rect(x0, y0, x1, y1, 0, 0, 0, 0, 0, 0, 0, 0, 0, M_FILL, c15);
      mark_drawn(x0, y0, x1 - 1, y1 - 1);
    }
}

// ---- command list ----

static int parse(uint32_t *list, int count, uint32_t *ex_regs, int *cycles_sum_out, int *cycles_last, int *last_cmd)
{
  uint32_t cyc_sum = 0, cyc = *cycles_last;
  uint32_t *start = list, *end = list + count;
  int cmd = 0;
  uint32_t len;
  V a, b;

  for (; list < end; list += 1 + len) {
    int16_t *s16 = (int16_t *)list;
    cmd = *list >> 24;
    len = cmd_lengths[cmd];
    if (list + 1 + len > end) { cmd = -1; break; }

    switch (cmd) {
    case 0x02:
      do_fill(s16[2] & 0x3FF, s16[3] & 0x1FF, s16[4] & 0x3FF, s16[5] & 0x1FF, list[0] & 0xFFFFFF);
      gput_sum(cyc_sum, cyc, gput_fill(s16[4] & 0x3FF, s16[5] & 0x1FF));
      break;
    case 0x20 ... 0x23:
    case 0x28 ... 0x2B:
      draw_poly(list, cmd);
      gput_sum(cyc_sum, cyc, gput_poly_base());
      break;
    case 0x2C ... 0x2F:
    case 0x3C ... 0x3F: {
      // Like NEON: without dithering, an upright textured quad drawn 1:1 is a rectangle.
      uint32_t simp[16];
      int gt = cmd >= 0x3C, n = 0;
      if (!g_dither)
        n = gt ? prim_try_simplify_quad_gt(simp, list) : prim_try_simplify_quad_t(simp, list);
      if (n) {
        g_tpage = (g_tpage & ~0x1FFu) | ((list[gt ? 5 : 4] >> 16) & 0x1FF);
        for (int i = 0; i < n; i++)
          textured_sprite(simp + 4 * i, simp[4 * i + 3] & 0x3FF, (simp[4 * i + 3] >> 16) & 0x1FF, &cyc_sum, &cyc);
        break;
      }
      draw_poly(list, cmd);
      gput_sum(cyc_sum, cyc, gt ? gput_poly_base_gt() : gput_poly_base_t());
      break;
    }
    case 0x24 ... 0x27:
      draw_poly(list, cmd);
      gput_sum(cyc_sum, cyc, gput_poly_base_t());
      break;
    case 0x30 ... 0x33:
    case 0x38 ... 0x3B:
      draw_poly(list, cmd);
      gput_sum(cyc_sum, cyc, gput_poly_base_g());
      break;
    case 0x34 ... 0x37:
      draw_poly(list, cmd);
      gput_sum(cyc_sum, cyc, gput_poly_base_gt());
      break;
    case 0x40 ... 0x47:
      a = (V){ s16[2] + g_offx, s16[3] + g_offy, list[0] & 0xFF, (list[0] >> 8) & 0xFF, (list[0] >> 16) & 0xFF, 0, 0 };
      b = a;
      b.x = s16[4] + g_offx; b.y = s16[5] + g_offy;
      draw_line(a, b, cmd);
      gput_sum(cyc_sum, cyc, gput_line(0));
      break;
    case 0x48 ... 0x4F: {
      uint32_t nv = 1, *lp = &list[2], xy = list[1];
      b = (V){ (int16_t)(xy & 0xFFFF) + g_offx, (int16_t)(xy >> 16) + g_offy,
               list[0] & 0xFF, (list[0] >> 8) & 0xFF, (list[0] >> 16) & 0xFF, 0, 0 };
      xy = *lp;
      for (;;) {
        a = b;
        b.x = (int16_t)(xy & 0xFFFF) + g_offx; b.y = (int16_t)(xy >> 16) + g_offy;
        draw_line(a, b, cmd);
        gput_sum(cyc_sum, cyc, gput_line(0));
        lp++; nv++;
        if (lp >= end) { cmd = -1; goto breakloop; }
        xy = *lp;
        if ((xy & 0xF000F000) == 0x50005000) break;
      }
      len += nv - 2;
      break;
    }
    case 0x50 ... 0x57:
      a = (V){ s16[2] + g_offx, s16[3] + g_offy, list[0] & 0xFF, (list[0] >> 8) & 0xFF, (list[0] >> 16) & 0xFF, 0, 0 };
      b = (V){ s16[6] + g_offx, s16[7] + g_offy, list[2] & 0xFF, (list[2] >> 8) & 0xFF, (list[2] >> 16) & 0xFF, 0, 0 };
      draw_line(a, b, cmd);
      gput_sum(cyc_sum, cyc, gput_line(0));
      break;
    case 0x58 ... 0x5F: {
      uint32_t nv = 1, *lp = &list[2], color = list[0], xy = list[1];
      b = (V){ (int16_t)(xy & 0xFFFF) + g_offx, (int16_t)(xy >> 16) + g_offy,
               color & 0xFF, (color >> 8) & 0xFF, (color >> 16) & 0xFF, 0, 0 };
      color = lp[0];
      for (;;) {
        xy = lp[1];
        a = b;
        b = (V){ (int16_t)(xy & 0xFFFF) + g_offx, (int16_t)(xy >> 16) + g_offy,
                 color & 0xFF, (color >> 8) & 0xFF, (color >> 16) & 0xFF, 0, 0 };
        draw_line(a, b, cmd);
        gput_sum(cyc_sum, cyc, gput_line(0));
        lp += 2; nv++;
        if (lp >= end) { cmd = -1; goto breakloop; }
        color = lp[0];
        if ((color & 0xF000F000) == 0x50005000) break;
      }
      len += (nv - 2) * 2;
      break;
    }
    case 0x60 ... 0x63: {
      int x = sext11(s16[2] + g_offx), y = sext11(s16[3] + g_offy);
      int w = s16[4] & 0x3FF, h = s16[5] & 0x1FF;
      draw_sprite(x, y, &w, &h, 0, 0, cmd, list[0], 0);
      gput_sum(cyc_sum, cyc, gput_sprite(w, h));
      break;
    }
    case 0x64 ... 0x67:
      textured_sprite(list, list[3] & 0x3FF, (list[3] >> 16) & 0x1FF, &cyc_sum, &cyc);
      break;
    case 0x68 ... 0x6B: {
      int x = sext11(s16[2] + g_offx), y = sext11(s16[3] + g_offy), w = 1, h = 1;
      draw_sprite(x, y, &w, &h, 0, 0, cmd, list[0], 0);
      gput_sum(cyc_sum, cyc, gput_sprite(1, 1));
      break;
    }
    case 0x70 ... 0x73: {
      int x = sext11(s16[2] + g_offx), y = sext11(s16[3] + g_offy), w = 8, h = 8;
      draw_sprite(x, y, &w, &h, 0, 0, cmd, list[0], 0);
      gput_sum(cyc_sum, cyc, gput_sprite(w, h));
      break;
    }
    case 0x74 ... 0x77:
      textured_sprite(list, 8, 8, &cyc_sum, &cyc);
      break;
    case 0x78 ... 0x7B: {
      int x = sext11(s16[2] + g_offx), y = sext11(s16[3] + g_offy), w = 16, h = 16;
      draw_sprite(x, y, &w, &h, 0, 0, cmd, list[0], 0);
      gput_sum(cyc_sum, cyc, gput_sprite(w, h));
      break;
    }
    case 0x7C ... 0x7F:
      textured_sprite(list, 16, 16, &cyc_sum, &cyc);
      break;
    case 0x1F:
    case 0x80 ... 0x9F:
    case 0xA0 ... 0xBF:
    case 0xC0 ... 0xDF:
      goto breakloop;
    case 0xE1:
      g_tpage = list[0] & 0x3FFF;
      g_e1dither = (list[0] >> 9) & 1;
      g_dither = (g_dallow && g_e1dither) || g_dforce;
      ex_regs[1] = list[0];
      break;
    case 0xE2:
      g_texwin = list[0] & 0xFFFFF;
      ex_regs[2] = list[0];
      break;
    case 0xE3:
      g_dx1 = list[0] & 0x3FF;
      g_dy1 = (list[0] >> 10) & 0x1FF;
      update_draw_area();
      ex_regs[3] = list[0];
      break;
    case 0xE4:
      g_dx2 = list[0] & 0x3FF;
      g_dy2 = (list[0] >> 10) & 0x1FF;
      update_draw_area();
      ex_regs[4] = list[0];
      break;
    case 0xE5:
      g_offx = sext11(list[0]);
      g_offy = sext11(list[0] >> 11);
      ex_regs[5] = list[0];
      break;
    case 0xE6:
      g_mask = list[0] & 3;
      ex_regs[6] = list[0];
      break;
    default:
      break;
    }
  }

breakloop:
  *cycles_sum_out += cyc_sum;
  *cycles_last = cyc;
  *last_cmd = cmd;
  ex_regs[1] = (ex_regs[1] & ~0x1FFu) | (g_tpage & 0x1FF);
  return (int)(list - start);
}

int metal_renderer_do_cmd_list(uint32_t *list, int count, uint32_t *ex_regs,
                               int *cycles_sum, int *cycles_last, int *last_cmd)
{
  int ret;
  @autoreleasepool {
    maybe_recycle();
    ret = parse(list, count, ex_regs, cycles_sum, cycles_last, last_cmd);
  }
  return ret;
}

void metal_renderer_sync_ecmds(uint32_t *ecmds)
{
  int d0 = 0, d1 = 0, d2 = 0;
  metal_renderer_do_cmd_list(ecmds + 1, 6, ecmds, &d0, &d1, &d2);
}

// ---- VRAM transfers ----

static void upload_rect(int x, int y, int w, int h)
{
  uint16_t *dst;
  uint32_t base = up_alloc((size_t)w * h, &dst);
  for (int r = 0; r < h; r++)
    memcpy(dst + (size_t)r * w, gpu.vram + (size_t)(y + r) * 1024 + x, (size_t)w * 2);
  set_scissor(kFull);
  emit_rect(x, y, x + w, y + h, 0, 0, w, h, 0, 0, 0, (uint32_t)w, 0, M_UPLOAD, base);
  mark(g_dirty, x, y, x + w - 1, y + h - 1);
  g_anyDirty = 1;
  // Tiles fully covered now match gpu.vram again.
  int tx0 = (x + 15) >> 4, tx1 = ((x + w) >> 4) - 1, ty0 = (y + 15) >> 4, ty1 = ((y + h) >> 4) - 1;
  if (tx0 <= tx1)
    for (int ty = ty0; ty <= ty1; ty++) g_gpuonly[ty] &= ~colmask(tx0, tx1);
  st[ST_UPLOADS]++;
}

void metal_renderer_update_caches(int x, int y, int w, int h, int state_changed)
{
  if (state_changed || !g_ready || w <= 0 || h <= 0) return;
  @autoreleasepool {
    maybe_recycle();
    x &= 1023; y &= 511;
    // The CPU write path does not wrap in x: a wide transfer runs into the next rows.
    if (x + w > 1024) { x = 0; w = 1024; h += 1; }
    if (h > 512) h = 512;
    if (y + h > 512) {
      upload_rect(x, y, w, 512 - y);
      upload_rect(x, 0, w, y + h - 512);
    } else {
      upload_rect(x, y, w, h);
    }
  }
}

void metal_vram_copy(const uint32_t *params, const uint32_t *ex_regs)
{
  uint32_t sx = params[1] & 0x3FF, sy = (params[1] >> 16) & 0x1FF;
  uint32_t dx = params[2] & 0x3FF, dy = (params[2] >> 16) & 0x1FF;
  int w = ((params[3] - 1) & 0x3FF) + 1, h = (((params[3] >> 16) - 1) & 0x1FF) + 1;
  @autoreleasepool {
    maybe_recycle();
    sync_if_dirty(sx, sy, sx + w - 1, sy + h - 1);
    uint32_t f = M_COPY | ((ex_regs[6] & 1) ? F_MSET : 0);
    set_scissor(kFull);
    int xs[2][3] = { { dx, imin(dx + w, 1024), 0 }, { 0, dx + w - 1024, 1024 - dx } };
    int ys[2][3] = { { dy, imin(dy + h, 512), 0 }, { 0, dy + h - 512, 512 - dy } };
    for (int i = 0; i < 2; i++)
      for (int j = 0; j < 2; j++) {
        int x0 = xs[i][0], x1 = xs[i][1], y0 = ys[j][0], y1 = ys[j][1];
        if (x1 <= x0 || y1 <= y0) continue;
        int u0 = sx + xs[i][2], v0 = sy + ys[j][2];
        emit_rect(x0, y0, x1, y1, u0, v0, u0 + (x1 - x0), v0 + (y1 - y0), 0, 0, 0, 0, 0, f, 0);
        mark_drawn(x0, y0, x1 - 1, y1 - 1);
      }
  }
}

// Bring gpu.vram up to date for a rectangle (no wrap) from the GPU copy.
static void download(int x0, int y0, int x1, int y1)
{
  x0 = imax(x0, 0); y0 = imax(y0, 0); x1 = imin(x1, 1023); y1 = imin(y1, 511);
  if (x0 > x1 || y0 > y1) return;
  uint64_t m = colmask(x0 >> 4, x1 >> 4), skip[32] = { 0 }, any = 0;
  int ry0 = 32, ry1 = -1;
  // Do not overwrite tiles that an unfinished CPU write has started filling.
  // (A write that has just started has written nothing yet: the transfer hook
  // downloads its own rectangle then, for writes that test the mask bit.)
  if (gpu.dma.h > 0 && !gpu.dma.is_read && (gpu.dma.offset || gpu.dma.y != gpu.dma_start.y)) {
    int dx = gpu.dma_start.x, dy = gpu.dma_start.y;
    int dx1 = dx + gpu.dma_start.w - 1, dy1 = dy + gpu.dma_start.h - 1;
    if (dx1 > 1023) { dx = 0; dx1 = 1023; }
    for (int y = dy; y <= dy1; y += 16) skip[(y & 511) >> 4] |= colmask(dx >> 4, dx1 >> 4);
    skip[(dy1 & 511) >> 4] |= colmask(dx >> 4, dx1 >> 4);
  }
  for (int ty = y0 >> 4; ty <= (y1 >> 4); ty++) {
    uint64_t b = g_gpuonly[ty] & m & ~skip[ty];
    if (b) { any |= b; ry0 = imin(ry0, ty); ry1 = ty; }
  }
  if (!any) return;
  int bx0 = __builtin_ctzll(any) * 16, bx1 = (63 - __builtin_clzll(any)) * 16 + 15;
  int by0 = ry0 * 16, by1 = ry1 * 16 + 15;
  end_pass();
  ensure_cb();
  id<MTLComputeCommandEncoder> ce = [g_cb computeCommandEncoder];
  int p[4] = { bx0, by0, bx1 - bx0 + 1, by1 - by0 + 1 };
  [ce setComputePipelineState:g_csDown];
  [ce setTexture:g_vram atIndex:0];
  [ce setBuffer:g_dlBuf offset:0 atIndex:0];
  [ce setBytes:p length:sizeof(p) atIndex:1];
  [ce dispatchThreads:MTLSizeMake(p[2], p[3], 1) threadsPerThreadgroup:MTLSizeMake(32, 8, 1)];
  [ce endEncoding];
  wait_all();
  const uint16_t *src = (const uint16_t *)g_dlBuf.contents;
  for (int ty = ry0; ty <= ry1; ty++) {
    uint64_t b = g_gpuonly[ty] & m & ~skip[ty];
    while (b) {
      int lo = __builtin_ctzll(b), hi = lo;
      while (hi < 63 && (b >> (hi + 1)) & 1) hi++;
      for (int y = ty * 16; y < ty * 16 + 16; y++)
        memcpy(gpu.vram + (size_t)y * 1024 + lo * 16, src + (size_t)y * 1024 + lo * 16, (size_t)(hi - lo + 1) * 32);
      uint64_t run = colmask(lo, hi);
      g_gpuonly[ty] &= ~run;
      b &= ~run;
    }
  }
  st[ST_DOWNLOADS]++;
}

void metal_vram_read(int x, int y, int w, int h)
{
  if (!g_ready || w <= 0 || h <= 0) return;
  @autoreleasepool {
    x &= 1023; y &= 511;
    if (x + w > 1024) { x = 0; w = 1024; h += 1; }
    if (h > 512) h = 512;
    if (y + h > 512) {
      download(x, y, x + w - 1, 511);
      download(x, 0, x + w - 1, y + h - 513);
    } else {
      download(x, y, x + w - 1, y + h - 1);
    }
  }
}

void metal_scanout_native(int y, int h)
{
  g_scanOk[0] = g_scanOk[1] = 0;  // 2x is off: older 2x screens must not be shown later
  g_late = 0;
  metal_vram_read(0, y, 1024, h);
}

// 2x screen: copy the shown rows into a CPU-visible buffer. Returns the previous
// frame's screen (one frame late) unless there is none yet, or this one finishes
// within NFS_PS1_METAL_SYNC_MS. While a newer screen
// waits (metal_frame_pending), gpulib calls again at the next vblank; with nothing
// drawn since, that call shows the newest screen.
static void *give_screen(int i, int *x, int *y, int *w, int *h, int *vram_h)
{
  st[ST_SCANOUTS]++;
  *x = 0;
  *y = 0;
  *vram_h = 1024;
  if (SC > 2) {
    g_picture = (const uint32_t *)g_scanBufs[i].contents;
    g_pictureW = g_scanW[i];
    g_pictureH = g_scanH[i];
    *w = 16;
    *h = 1;
    return g_standIn;
  }
  *w = g_scanW[i];
  *h = g_scanH[i];
  return g_scanBufs[i].contents;
}

static void *get_enhancement_buffer(int *x, int *y, int *w, int *h, int *vram_h)
{
  int rows = *h * SC, cols = imin(1024, (gpu.screen.w * SC + 31) & ~31);
  if (rows <= 0 || cols <= 0) return NULL;
  if (rows > 1024) rows = 1024;
  int cur = g_set, prev = cur ^ 1;
  int p[8] = { *x * SC, *y * SC, rows, cols };
  if (SC > 2) {
    // The core has already set its 2x output size for this screen.
    int outW = gpu.state.w_out_old / 2 * SC, outH = gpu.state.h_out_old / 2 * SC;
    if (outW <= 0 || outH <= 0 || outW > 512 * SC || outH > 256 * SC) return NULL;
    p[0] += imax(0, -gpu.screen.x) * SC;
    p[2] = *w * SC;
    p[3] = *h * SC;
    p[4] = imax(0, gpu.screen.x) * SC;
    p[5] = imax(0, gpu.screen.y) * SC;
    p[6] = cols = outW;
    p[7] = rows = outH;
  }
  if (!g_gpuWork && g_scanOk[prev] && !memcmp(p, g_scanP[prev], sizeof(p))) {
    @autoreleasepool {
      if (g_frameCb[prev]) {
        if (g_frameCb[prev].status < MTLCommandBufferStatusCompleted) st[ST_WAITS]++;
        [g_frameCb[prev] waitUntilCompleted];
        g_frameCb[prev] = nil;
      }
    }
    g_late = 0;
    return give_screen(prev, x, y, w, h, vram_h);
  }
  @autoreleasepool {
    end_pass();
    ensure_cb();
    id<MTLComputeCommandEncoder> ce = [g_cb computeCommandEncoder];
    [ce setComputePipelineState:SC > 2 ? g_csPicture : g_csScan];
    [ce setTexture:g_vram atIndex:0];
    [ce setBuffer:g_scanBufs[cur] offset:0 atIndex:0];
    [ce setBytes:p length:sizeof(p) atIndex:1];
    [ce dispatchThreads:MTLSizeMake(cols, rows, 1) threadsPerThreadgroup:MTLSizeMake(32, 8, 1)];
    [ce endEncoding];
    commit();
    g_gpuWork = 0;
    g_frameCb[cur] = g_lastCb;
    memcpy(g_scanP[cur], p, sizeof(p));
    g_scanW[cur] = SC > 2 ? cols : *w * SC;
    g_scanH[cur] = SC > 2 ? rows : *h * SC;
    g_scanOk[cur] = 1;
    int show = g_scanOk[prev] ? prev : cur;
    if (show != cur && g_syncUs > 0) {
      const uint64_t end = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) + (uint64_t)g_syncUs * 1000;
      while (g_frameCb[cur].status < MTLCommandBufferStatusCompleted && clock_gettime_nsec_np(CLOCK_UPTIME_RAW) < end)
        usleep(50);
      if (g_frameCb[cur].status == MTLCommandBufferStatusCompleted) show = cur;
    }
    g_late = show != cur;
    // The next frame reuses the previous frame's staging chunks: wait for that
    // frame (normally done long ago). With no previous screen, wait for this one.
    if (g_frameCb[show]) {
      if (g_frameCb[show].status < MTLCommandBufferStatusCompleted) st[ST_WAITS]++;
      [g_frameCb[show] waitUntilCompleted];
    }
    if (g_frameCb[prev]) [g_frameCb[prev] waitUntilCompleted];
    g_frameCb[prev] = nil;
    g_set = prev;
    g_vtxBufs = g_vtxSets[prev];
    g_upBufs = g_upSets[prev];
    reset_arenas();
    return give_screen(show, x, y, w, h, vram_h);
  }
}

// ---- setup ----

static int build(void)
{
  NSError *err = nil;
  char prefix[96];
  snprintf(prefix, sizeof(prefix), "#include <metal_stdlib>\nconstant int S = %d;\n", SC);
  NSString *src = [NSString stringWithFormat:@"%s%s", prefix, kShader];
  MTLCompileOptions *opt = [MTLCompileOptions new];
  id<MTLLibrary> lib = [g_dev newLibraryWithSource:src options:opt error:&err];
  if (!lib) {
    fprintf(stderr, "MetalGPU: shader compile failed: %s\n", err.localizedDescription.UTF8String);
    return -1;
  }
  MTLRenderPipelineDescriptor *pd = [MTLRenderPipelineDescriptor new];
  pd.vertexFunction = [lib newFunctionWithName:@"psxVertex"];
  pd.fragmentFunction = [lib newFunctionWithName:@"psxDraw"];
  pd.colorAttachments[0].pixelFormat = MTLPixelFormatR16Uint;
  g_pso = [g_dev newRenderPipelineStateWithDescriptor:pd error:&err];
  g_csScan = [g_dev newComputePipelineStateWithFunction:[lib newFunctionWithName:@"psxScanout"] error:&err];
  g_csDown = [g_dev newComputePipelineStateWithFunction:[lib newFunctionWithName:@"psxDownload"] error:&err];
  g_csPicture = [g_dev newComputePipelineStateWithFunction:[lib newFunctionWithName:@"psxPicture"] error:&err];
  if (!g_pso || !g_csScan || !g_csDown || !g_csPicture) {
    fprintf(stderr, "MetalGPU: pipeline failed: %s\n", err.localizedDescription.UTF8String);
    return -1;
  }
  MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatR16Uint
                                                                                width:VW height:VH mipmapped:NO];
  td.storageMode = MTLStorageModePrivate;
  td.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
  g_vram = [g_dev newTextureWithDescriptor:td];
  td.usage = MTLTextureUsageShaderRead;
  g_vramRead = [g_dev newTextureWithDescriptor:td];
  for (int i = 0; i < 2; i++) {
    g_scanBufs[i] = [g_dev newBufferWithLength:SC > 2 ? (NSUInteger)(512 * SC) * (256 * SC) * 4 : 1024 * 1024 * 2
                                       options:MTLResourceStorageModeShared];
    g_vtxSets[i] = [NSMutableArray array];
    g_upSets[i] = [NSMutableArray array];
    chunk(g_vtxSets[i], 0);
    chunk(g_upSets[i], 0);
  }
  g_vtxBufs = g_vtxSets[0];
  g_upBufs = g_upSets[0];
  g_dlBuf = [g_dev newBufferWithLength:1024 * 512 * 2 options:MTLResourceStorageModeShared];
  g_rpd = [MTLRenderPassDescriptor renderPassDescriptor];
  g_rpd.colorAttachments[0].texture = g_vram;
  g_rpd.colorAttachments[0].loadAction = MTLLoadActionLoad;
  g_rpd.colorAttachments[0].storeAction = MTLStoreActionStore;
  return (g_vram && g_vramRead && g_scanBufs[0] && g_scanBufs[1] && g_dlBuf) ? 0 : -1;
}

// Start from black VRAM on both textures.
static void clear_vram(void)
{
  MTLRenderPassDescriptor *clr = [MTLRenderPassDescriptor renderPassDescriptor];
  clr.colorAttachments[0].texture = g_vram;
  clr.colorAttachments[0].loadAction = MTLLoadActionClear;
  clr.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0);
  clr.colorAttachments[0].storeAction = MTLStoreActionStore;
  id<MTLCommandBuffer> cb = [g_queue commandBuffer];
  [[cb renderCommandEncoderWithDescriptor:clr] endEncoding];
  id<MTLBlitCommandEncoder> blit = [cb blitCommandEncoder];
  [blit copyFromTexture:g_vram toTexture:g_vramRead];
  [blit endEncoding];
  [cb commit];
  [cb waitUntilCompleted];
}

// Nothing drawn, queued or shown yet.
static void start_state(void)
{
  clear_vram();
  g_set = 0;
  g_vtxBufs = g_vtxSets[0];
  g_upBufs = g_upSets[0];
  g_scanOk[0] = g_scanOk[1] = 0;
  g_picture = NULL;
  g_late = 0;
  reset_arenas();
  memset(g_dirty, 0, sizeof(g_dirty));
  memset(g_gpuonly, 0, sizeof(g_gpuonly));
  g_anyDirty = 0;
  g_wantSc = g_encSc = kFull;
  update_draw_area();
}

// Change the scale while a game runs: bring VRAM back at original size, then start again from it.
// What is on the screen looks original for one frame, until the game draws the next.
static void rescale(void)
{
  @autoreleasepool {
    int old = SC;
    metal_vram_read(0, 0, 1024, 512);
    wait_all();
    SC = g_wantScale;
    if (build() != 0) {
      SC = g_wantScale = old;
      if (build() != 0) { fprintf(stderr, "MetalGPU: could not change the scale\n"); return; }
    }
    start_state();
    upload_rect(0, 0, 1024, 512);
  }
}

void metal_set_render_scale(int scale)
{
  g_wantScale = imax(2, imin(4, scale));
  if (g_ready && !g_shadow && SC > 1 && SC != g_wantScale) rescale();
}

int metal_render_scale(void) { return SC; }

const uint32_t *metal_take_picture(int *w, int *h)
{
  const uint32_t *p = g_picture;
  g_picture = NULL;
  *w = g_pictureW;
  *h = g_pictureH;
  return p;
}

int metal_renderer_init(void)
{
  @autoreleasepool {
    const char *one = getenv("NFS_PS1_METAL_SCALE");
    const int scale = one && atoi(one) == 1 ? 1 : g_wantScale;
    if (!g_dev) {
      SC = scale;
      const char *sync = getenv("NFS_PS1_METAL_SYNC_MS");
      g_syncUs = sync ? imax(0, imin(8, atoi(sync))) * 1000 : 0;
      g_dev = MTLCreateSystemDefaultDevice();
      // Programmable blending (reading the target in the shader) needs an Apple GPU.
      if (!g_dev || ![g_dev supportsFamily:MTLGPUFamilyApple1]) { g_dev = nil; return -1; }
      g_queue = [g_dev newCommandQueue];
      if (build() != 0) { g_dev = nil; return -1; }
    } else {
      wait_all();
      if (SC != scale) {
        SC = scale;
        if (build() != 0) { g_dev = nil; return -1; }
      }
    }
    g_tpage = g_texwin = g_mask = 0;
    g_dx1 = g_dy1 = g_dx2 = g_dy2 = g_offx = g_offy = 0;
    g_e1dither = g_dither = 0;
    start_state();
    g_ready = 1;
  }
  return 0;
}

void metal_renderer_finish(void)
{
  if (!g_ready) return;
  @autoreleasepool { wait_all(); }
  g_ready = 0;
}

void metal_renderer_flush_queues(void) {}
void metal_renderer_set_interlace(int enable, int is_odd) { (void)enable; (void)is_odd; }
void metal_renderer_notify_screen_change(const struct psx_gpu_screen *screen) { (void)screen; }

void metal_renderer_set_config(const struct rearmed_cbs *cbs)
{
  g_dallow = cbs->dithering != 0;
  g_dforce = cbs->dithering >> 1;
  g_dither = (g_dallow && g_e1dither) || g_dforce;
  // The Metal renderer (and the compare shadow) runs on the emulation thread only:
  // gpulib's threaded GPU (gpu_async) would call it from a second thread. gpu.c's
  // renderer_set_config caller passes cbs->thread_rendering to gpu_async_enable
  // right after this, and cbs is the core's own writable pl_rearmed_cbs.
  if (cbs->thread_rendering) ((struct rearmed_cbs *)cbs)->thread_rendering = 0;
  if (g_shadow) return;
  if (SC >= 2) {
    gpu.get_enhancement_bufer = get_enhancement_buffer;
    if (cbs->pl_set_gpu_caps) cbs->pl_set_gpu_caps(GPU_CAP_SUPPORTS_2X);
  }
}

void metal_set_shadow(int on) { g_shadow = on; }
int metal_frame_pending(void) { return g_late; }

long metal_compare(int x, int y, int w, int h, uint16_t *out)
{
  x = imax(x, 0); y = imax(y, 0);
  w = imin(w, 1024 - x); h = imin(h, 512 - y);
  if (!g_ready || w <= 0 || h <= 0) return 0;
  @autoreleasepool {
    end_pass();
    ensure_cb();
    id<MTLComputeCommandEncoder> ce = [g_cb computeCommandEncoder];
    int p[4] = { x, y, w, h };
    [ce setComputePipelineState:g_csDown];
    [ce setTexture:g_vram atIndex:0];
    [ce setBuffer:g_dlBuf offset:0 atIndex:0];
    [ce setBytes:p length:sizeof(p) atIndex:1];
    [ce dispatchThreads:MTLSizeMake(w, h, 1) threadsPerThreadgroup:MTLSizeMake(32, 8, 1)];
    [ce endEncoding];
    wait_all();
  }
  const uint16_t *src = (const uint16_t *)g_dlBuf.contents;
  long diff = 0;
  for (int r = 0; r < h; r++) {
    const uint16_t *a = src + (size_t)(y + r) * 1024 + x, *b = gpu.vram + (size_t)(y + r) * 1024 + x;
    for (int c = 0; c < w; c++) diff += (a[c] & 0x7FFF) != (b[c] & 0x7FFF);
    if (out) memcpy(out + (size_t)r * w, a, (size_t)w * 2);
  }
  return diff;
}

void metal_gpu_stats(unsigned long long out[8])
{
  memcpy(out, st, sizeof(st));
}

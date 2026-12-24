"""Let native/GPUSwitch.c choose Metal or the NEON renderer inside gpulib.

The NEON entry points become neon_renderer_*. gpulib gets three hooks: VRAM-to-VRAM
copies go through the chosen renderer, and a CPU VRAM read or an original-size
screen first brings gpu.vram up to date from the Metal copy.
"""
import re
from reference import original

HOOKS = (
    '\n// native/GPUSwitch.c\n'
    'void renderer_vram_copy(struct psx_gpu *gpu, const uint32_t *params);\n'
    'void renderer_vram_transfer_hook(int x, int y, int w, int h, int is_read);\n'
    'void renderer_scanout_hook(int src_y, int h);\n'
    'int  renderer_frame_pending(void);\n'
)


def replace_once(text, old, new):
    if text.count(old) != 1:
        raise ValueError('metal_core: expected one match for ' + repr(old[:60]))
    return text.replace(old, new)


def write(core, rel, text):
    path = core/rel
    # Leave the file time alone when nothing changed, so make does not rebuild it.
    if not path.exists() or path.read_text() != text:
        path.write_text(text)


def configure(core):
    rel = 'plugins/gpu_neon/psx_gpu_if.c'
    text = original(core, rel)
    text, n = re.subn(r'\brenderer_(\w+)\(', r'neon_renderer_\1(', text)
    if n < 9:
        raise ValueError('metal_core: NEON renderer entry points not found')
    write(core, rel, text)

    rel = 'plugins/gpulib/gpu.h'
    text = original(core, rel)
    anchor = 'int  do_vram_copy(uint16_t *vram, const uint32_t *ex_regs, const uint32_t *params);\n'
    write(core, rel, replace_once(text, anchor, anchor + HOOKS))

    rel = 'plugins/gpulib/gpu.c'
    text = original(core, rel)
    text = replace_once(text, '  if (is_read) {\n    const uint16_t *mem = VRAM_MEM_XY(gpu->vram, gpu->dma.x, gpu->dma.y);',
                        '  renderer_vram_transfer_hook(gpu->dma.x, gpu->dma.y, gpu->dma.w, gpu->dma.h, is_read);\n'
                        '  if (is_read) {\n    const uint16_t *mem = VRAM_MEM_XY(gpu->vram, gpu->dma.x, gpu->dma.y);')
    text = replace_once(text, '        do_vram_copy(gpu->vram, gpu->ex_regs, data + pos);',
                        '        renderer_vram_copy(gpu, data + pos);')
    text = replace_once(text, '      sync_renderer(&gpu);\n      memcpy(freeze->ulControl, gpu.regs',
                        '      sync_renderer(&gpu);\n      renderer_vram_transfer_hook(0, 0, 1024, 512, 1);\n'
                        '      memcpy(freeze->ulControl, gpu.regs')
    text = replace_once(text, '  if (updated) {\n    gpu.state.fb_dirty_display_area = 0;',
                        '  if (updated) {\n    gpu.state.fb_dirty_display_area = renderer_frame_pending();')
    # The core counts frames at the end of vblank but shows the picture at its start. A game
    # that flips during vblank had already flipped in the same counted frame, so the core
    # kept that finished picture off the screen when frame skipping is available.
    text = replace_once(text, '          if (flip_delay)\n            decide_frameskip(&gpu, flip_delay);\n',
                        '          if (flip_delay)\n            decide_frameskip(&gpu, flip_delay);\n'
                        '          else if (!gpu.frameskip.active)\n            gpu.frameskip.frame_ready = 1;\n')
    write(core, rel, text)

    rel = 'plugins/gpulib/vout_pl.c'
    text = original(core, rel)
    text = replace_once(text, '  check_mode_change(gpu, 0);\n  if (gpu->state.enhancement_active) {\n    if (!gpu->state.enhancement_was_active)',
                        '  check_mode_change(gpu, 0);\n  if (!gpu->state.enhancement_active)\n'
                        '    renderer_scanout_hook(src_y, h + 1);\n'
                        '  if (gpu->state.enhancement_active) {\n    if (!gpu->state.enhancement_was_active)')
    write(core, rel, text)

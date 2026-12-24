#include "Player.h"
#include "libretro.h"
#ifndef PS_REFERENCE
#include "gpu.h"
#include "MetalGPU.h"
#endif
#include <stdbool.h>
#include <setjmp.h>
#include <stdio.h>
#include <stdarg.h>
#include <stdlib.h>
#include <string.h>
#include <limits.h>

static char saves[PATH_MAX], error[384];
static jmp_buf fault;
static bool initialized, loaded;
static uint16_t pad;
static int16_t sticks[2][2];
static bool dualshock;
static const char *cpu_clock="auto";   // PS1 CPU speed in percent. "auto" is the core's normal speed.
void ps_set_sticks(int16_t lx, int16_t ly, int16_t rx, int16_t ry) {
    sticks[0][0]=lx; sticks[0][1]=ly;
    sticks[1][0]=rx; sticks[1][1]=ry;
}
static bool enhanced_video, video_option_changed;
static unsigned width, height, sample_grid = 1;
static uint64_t video_serial;
static uint32_t pixels[2048*1024];
static const uint32_t *shown = pixels;
void ps_set_render_scale(int scale) {
    // The last picture may sit in a Metal buffer that a new scale replaces.
    if(shown!=pixels) { memcpy(pixels,shown,(size_t)width*height*4); shown=pixels; }
#ifndef PS_REFERENCE
    metal_set_render_scale(scale);
#endif
    if (enhanced_video == (scale > 1)) return;
    enhanced_video = scale > 1;
    video_option_changed = true;
}
uint64_t ps_video_serial(void) { return video_serial; }
unsigned ps_sample_grid(void) { return sample_grid; }
static PSAudio output;
static retro_audio_buffer_status_callback_t buffer_status;
static double fps = 60;
static unsigned skipped;
#ifndef PS_REFERENCE
extern int ps_select_module(const char *);
extern void ps_clear_module(void);
#endif
void ps_missing(const char *revision, const char *overlay, unsigned pc, unsigned word) {
    snprintf(error,sizeof(error),"%s · %s · missing native code at PC %08X (word %08X)",revision,overlay,pc,word);
    longjmp(fault,1);
}
static void log_message(enum retro_log_level level,const char *format,...) {
    if(level < RETRO_LOG_WARN) return;
    va_list args; va_start(args,format); vfprintf(stderr,format,args); va_end(args);
}
static bool environment(unsigned cmd, void *data) {
    switch(cmd) {
        case RETRO_ENVIRONMENT_GET_LOG_INTERFACE: ((struct retro_log_callback *)data)->log=log_message; return true;
        case RETRO_ENVIRONMENT_GET_SYSTEM_DIRECTORY:
        case RETRO_ENVIRONMENT_GET_SAVE_DIRECTORY: *(const char **)data=saves; return true;
        case RETRO_ENVIRONMENT_GET_CAN_DUPE: *(bool *)data=true; return true;
        case RETRO_ENVIRONMENT_SET_PIXEL_FORMAT: return *(enum retro_pixel_format *)data==RETRO_PIXEL_FORMAT_XRGB8888;
        case RETRO_ENVIRONMENT_GET_INPUT_BITMASKS: return true;
        case RETRO_ENVIRONMENT_SET_AUDIO_BUFFER_STATUS_CALLBACK:
            buffer_status = data ? ((struct retro_audio_buffer_status_callback *)data)->callback : NULL;
            return true;
        case RETRO_ENVIRONMENT_GET_VARIABLE_UPDATE:
            *(bool *)data = video_option_changed;
            video_option_changed = false;
            return true;
        case RETRO_ENVIRONMENT_GET_VARIABLE: {
            struct retro_variable *v=data;
            if(!strcmp(v->key,"pcsx_rearmed_rgb32_output")) v->value="enabled";
            else if(!strcmp(v->key,"pcsx_rearmed_neon_enhancement_enable")) v->value=enhanced_video ? "enabled" : "disabled";
            else if(!strcmp(v->key,"pcsx_rearmed_bios")) v->value="HLE";
            else if(!strcmp(v->key,"pcsx_rearmed_psxclock")) v->value=cpu_clock;
            else if(!strcmp(v->key,"pcsx_rearmed_memcard1")) v->value="serial";
            else if(!strcmp(v->key,"pcsx_rearmed_memcard2")) v->value="disabled";
            // The host decides when to skip (see ps_frame_ex). At most 3 in a row.
            else if(!strcmp(v->key,"pcsx_rearmed_frameskip_type")) v->value="auto";
            else if(!strcmp(v->key,"pcsx_rearmed_frameskip_interval")) v->value="3";
            else return false;
            return true;
        }
        default: return false;
    }
}
static void video(const void *data,unsigned w,unsigned h,size_t pitch) {
    if(!data) { ++skipped; return; }
    if(!w || !h || w>1024 || h>512 || pitch<w*4) return;
    width=w; height=h;
    ++video_serial;
    shown=pixels;
#ifndef PS_REFERENCE
    // Above 2x Metal hands over its own picture. Without one, the screen was blanked.
    if(ps_gpu_backend() && metal_render_scale()>2 && gpu.state.enhancement_active) {
        int pw=0,ph=0; const uint32_t *picture=metal_take_picture(&pw,&ph);
        sample_grid=metal_render_scale();
        if(picture) { shown=picture; width=pw; height=ph; return; }
        width=w/2*sample_grid; height=h/2*sample_grid;
        memset(pixels,0,(size_t)width*height*4);
        return;
    }
    sample_grid = gpu.state.enhancement_active && w == 2u * gpu.screen.hres && !(h & 1) ? 2 : 1;
#endif
    for(unsigned y=0;y<h;y++) memcpy(pixels+w*y,(const char *)data+y*pitch,w*4);
}
static void poll_pad(void) {}
static int16_t input(unsigned port,unsigned device,unsigned index,unsigned id) {
    if(port) return 0;
    if(device==RETRO_DEVICE_ANALOG && index<2 && id<2) return sticks[index][id];
    if(device!=RETRO_DEVICE_JOYPAD || index) return 0;
    return id==RETRO_DEVICE_ID_JOYPAD_MASK ? (int16_t)pad : id<16 && (pad & (1<<id)) ? 1 : 0;
}
static size_t samples(const int16_t *p,size_t frames) { if(output) output(p,frames); return frames; }
static void sample(int16_t l,int16_t r) { int16_t p[]={l,r}; samples(p,1); }
int ps_start(const char *module,const char *cue,const char *saveDirectory,PSAudio audio) {
    ps_end();
    error[0]=0;
    if(strlcpy(saves,saveDirectory,sizeof(saves))>=sizeof(saves)) {strcpy(error,"Card directory path too long");return 0;}
#ifndef PS_REFERENCE
    if(!ps_select_module(module)) {strcpy(error,"No native module for this revision");return 0;}
#endif
    if(setjmp(fault)) return 0;
    output=audio; pad=0; buffer_status=NULL; skipped=0; fps=60; width=height=0; video_serial=0; sample_grid=1; shown=pixels; video_option_changed=false;
    ps_set_sticks(0,0,0,0);
    dualshock=ps_module_dualshock(module);
    // New pictures a second in a race, at normal speed and at the speed chosen here (percent of a real PS1's clock):
    // NFS III 47 to 48.5 at 80, NFS II 24 to 45 at 100, High Stakes 39 to 58 at 100. Their race clocks stay right.
    // Keep Porsche Unleashed at normal speed: it moves the race one step per picture, so more pictures make it run too fast.
    cpu_clock=!strcmp(module,"need-for-speed-iii") ? "80" :
              !strcmp(module,"need-for-speed-ii") || !strcmp(module,"high-stakes") ? "100" : "auto";
    retro_set_environment(environment);
    retro_set_video_refresh(video); retro_set_audio_sample(sample); retro_set_audio_sample_batch(samples);
    retro_set_input_poll(poll_pad); retro_set_input_state(input);
    retro_init(); initialized=true;
    struct retro_game_info info={.path=cue};
    loaded=retro_load_game(&info);
    if(!loaded) snprintf(error,sizeof(error),"Disc could not boot from %s",cue);
    else {
        // PCSX-ReARMed's DualShock subclass. Original fixture discs poll a standard pad.
        unsigned controller=dualshock ? RETRO_DEVICE_SUBCLASS(RETRO_DEVICE_ANALOG,1) : RETRO_DEVICE_JOYPAD;
        retro_set_controller_port_device(0,controller);
        struct retro_system_av_info av;
        retro_get_system_av_info(&av);
        fps = av.timing.fps > 1 ? av.timing.fps : 60;
    }
    return loaded;
}
double ps_fps(void) { return fps; }
unsigned ps_skipped_frames(void) { return skipped; }
int ps_frame(uint16_t buttons) { return ps_frame_ex(buttons, 0); }
int ps_frame_ex(uint16_t buttons, int skipVideo) {
    if(!loaded || error[0] || setjmp(fault)) return 0;
    if(buffer_status) buffer_status(true, skipVideo ? 0 : 100, skipVideo != 0);
    pad=buttons;
    if(!dualshock) {
        if(sticks[0][0]<-11468) pad |= 1u<<RETRO_DEVICE_ID_JOYPAD_LEFT;
        if(sticks[0][0]>11468) pad |= 1u<<RETRO_DEVICE_ID_JOYPAD_RIGHT;
        if(sticks[0][1]<-11468) pad |= 1u<<RETRO_DEVICE_ID_JOYPAD_UP;
        if(sticks[0][1]>11468) pad |= 1u<<RETRO_DEVICE_ID_JOYPAD_DOWN;
    }
    retro_run(); return 1;
}
const uint32_t *ps_pixels(void) {return shown;}
unsigned ps_width(void) {return width;}
unsigned ps_height(void) {return height;}
const char *ps_error(void) {return error;}
void ps_end(void) {
    if(loaded) retro_unload_game();
    if(initialized) retro_deinit();
    loaded=initialized=false; output=NULL;
#ifndef PS_REFERENCE
    ps_clear_module();
#endif
}

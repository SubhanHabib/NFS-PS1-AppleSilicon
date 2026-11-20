#include "Player.h"
#include "libretro.h"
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
static unsigned width, height;
static uint32_t pixels[1024*512];
static PSAudio output;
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
        case RETRO_ENVIRONMENT_GET_VARIABLE: {
            struct retro_variable *v=data;
            if(!strcmp(v->key,"pcsx_rearmed_rgb32_output")) v->value="enabled";
            else if(!strcmp(v->key,"pcsx_rearmed_bios")) v->value="HLE";
            else if(!strcmp(v->key,"pcsx_rearmed_memcard1")) v->value="serial";
            else if(!strcmp(v->key,"pcsx_rearmed_memcard2")) v->value="disabled";
            else return false;
            return true;
        }
        default: return false;
    }
}
static void video(const void *data,unsigned w,unsigned h,size_t pitch) {
    if(!data || !w || !h || w>1024 || h>512 || pitch<w*4) return;
    width=w; height=h;
    for(unsigned y=0;y<h;y++) memcpy(pixels+w*y,(const char *)data+y*pitch,w*4);
}
static void poll_pad(void) {}
static int16_t input(unsigned port,unsigned device,unsigned index,unsigned id) {
    if(port || device!=RETRO_DEVICE_JOYPAD || index) return 0;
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
    output=audio; pad=0; width=height=0;
    retro_set_environment(environment);
    retro_set_video_refresh(video); retro_set_audio_sample(sample); retro_set_audio_sample_batch(samples);
    retro_set_input_poll(poll_pad); retro_set_input_state(input);
    retro_init(); initialized=true;
    struct retro_game_info info={.path=cue};
    loaded=retro_load_game(&info);
    if(!loaded) snprintf(error,sizeof(error),"Disc could not boot from %s",cue);
    else retro_set_controller_port_device(0,RETRO_DEVICE_JOYPAD);
    return loaded;
}
int ps_frame(uint16_t buttons) {
    if(!loaded || error[0] || setjmp(fault)) return 0;
    pad=buttons; retro_run(); return 1;
}
const uint32_t *ps_pixels(void) {return pixels;}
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

// Headless Mac benchmark for the native player. Same pad drive as tests/runner.c.
// argv: module cue private-dir frames [first:last:mask ...]
// Env: PS1_ENHANCE=1 (2x render), PS1_SCALE=1..4 (any scale), PS1_TIME_FROM=<frame> (stats window start),
//      PS1_CAPTURE=3000,6000,... (PNG dumps into PS1_OUT, default private-dir),
//      PS1_DRIVE=1 (steering driver after frame 8050), PS1_FRAMES_CSV=<file>.
// The GPU plugin entry points are wrapped with timers, so the report splits
// GPU command work (GP0/DMA, includes rasterizing for a synchronous renderer)
// and scanout (GPU_vBlank: lace update, vout conversion, frontend copy) from everything else in each guest frame.
#include "Player.h"
#include "plugins.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <inttypes.h>
#include <time.h>
#include <zlib.h>

static double now_ms(void) {
    struct timespec t; clock_gettime(CLOCK_MONOTONIC_RAW,&t);
    return t.tv_sec*1e3+t.tv_nsec/1e6;
}
static double gpu_cmd, gpu_scan;
static GPUwriteStatus o_writeStatus; static GPUwriteData o_writeData; static GPUwriteDataMem o_writeDataMem;
static GPUreadStatus o_readStatus; static GPUreadData o_readData; static GPUreadDataMem o_readDataMem;
static GPUdmaChain o_dmaChain; static GPUvBlank o_vBlank;
#define TIMED(acc, call) do { double t0_=now_ms(); call; acc+=now_ms()-t0_; } while(0)
static void w_writeStatus(uint32_t v) { TIMED(gpu_cmd, o_writeStatus(v)); }
static void w_writeData(uint32_t v) { TIMED(gpu_cmd, o_writeData(v)); }
static void w_writeDataMem(uint32_t *p,int n) { TIMED(gpu_cmd, o_writeDataMem(p,n)); }
static uint32_t w_readStatus(void) { uint32_t r; TIMED(gpu_cmd, r=o_readStatus()); return r; }
static uint32_t w_readData(void) { uint32_t r; TIMED(gpu_cmd, r=o_readData()); return r; }
static void w_readDataMem(uint32_t *p,int n) { TIMED(gpu_cmd, o_readDataMem(p,n)); }
static long w_dmaChain(uint32_t *a,uint32_t b,uint32_t *c,int32_t *d) { long r; TIMED(gpu_cmd, r=o_dmaChain(a,b,c,d)); return r; }
static void w_vBlank(int a,int b) { TIMED(gpu_scan, o_vBlank(a,b)); }
static void wrap_gpu(void) {
    o_writeStatus=GPU_writeStatus; GPU_writeStatus=w_writeStatus;
    o_writeData=GPU_writeData; GPU_writeData=w_writeData;
    o_writeDataMem=GPU_writeDataMem; GPU_writeDataMem=w_writeDataMem;
    o_readStatus=GPU_readStatus; GPU_readStatus=w_readStatus;
    o_readData=GPU_readData; GPU_readData=w_readData;
    o_readDataMem=GPU_readDataMem; GPU_readDataMem=w_readDataMem;
    o_dmaChain=GPU_dmaChain; GPU_dmaChain=w_dmaChain;
    o_vBlank=GPU_vBlank; GPU_vBlank=w_vBlank;
}

static uint64_t stereo, nonzero;
static void audio(const int16_t *p,size_t n) {
    stereo+=n;
    for(size_t i=0;i<2*n;i++) nonzero+=p[i]!=0;
}

static void chunk(FILE *f,const char *type,const unsigned char *data,uint32_t n) {
    unsigned char be[4]={n>>24,n>>16,n>>8,n};
    fwrite(be,1,4,f); fwrite(type,1,4,f); if(n) fwrite(data,1,n,f);
    uLong crc=crc32(crc32(0,(const Bytef*)type,4),data,n);
    unsigned char c[4]={crc>>24,crc>>16,crc>>8,crc}; fwrite(c,1,4,f);
}
static int write_png(const char *path) {
    unsigned w=ps_width(),h=ps_height(); if(!w||!h) return 0;
    size_t raw=(size_t)h*(1+3*w); unsigned char *rows=malloc(raw);
    for(unsigned y=0;y<h;y++) {
        unsigned char *r=rows+y*(1+3*w); r[0]=0;
        for(unsigned x=0;x<w;x++) { uint32_t c=ps_pixels()[y*w+x]; r[1+3*x]=c>>16; r[2+3*x]=c>>8; r[3+3*x]=c; }
    }
    uLongf zn=compressBound(raw); unsigned char *z=malloc(zn);
    if(compress2(z,&zn,rows,raw,6)!=Z_OK) return 0;
    FILE *f=fopen(path,"wb"); if(!f) return 0;
    fwrite("\x89PNG\r\n\x1a\n",1,8,f);
    unsigned char ihdr[13]={w>>24,w>>16,w>>8,w,h>>24,h>>16,h>>8,h,8,2,0,0,0};
    chunk(f,"IHDR",ihdr,13); chunk(f,"IDAT",z,(uint32_t)zn); chunk(f,"IEND",NULL,0);
    fclose(f); free(rows); free(z); return 1;
}
static int cmp(const void *a,const void *b){double x=*(const double*)a,y=*(const double*)b;return x<y?-1:x>y;}

int main(int argc,char **argv) {
    if(argc<5) { fprintf(stderr,"usage: bench module cue private-dir frames [first:last:mask ...]\n"); return 2; }
    if(!ps_start(argv[1],argv[2],argv[3],audio)) {fprintf(stderr,"%s\n",ps_error());return 1;}
    int enhance=getenv("PS1_ENHANCE") && atoi(getenv("PS1_ENHANCE"));
    ps_set_render_scale(getenv("PS1_SCALE")?atoi(getenv("PS1_SCALE")):enhance?2:1);
    wrap_gpu();
    int total=atoi(argv[4]);
    int from=getenv("PS1_TIME_FROM")?atoi(getenv("PS1_TIME_FROM")):0;
    int drive=getenv("PS1_DRIVE") && !strcmp(argv[1],"high-stakes");
    const char *outdir=getenv("PS1_OUT")?getenv("PS1_OUT"):argv[3];
    const char *capture=getenv("PS1_CAPTURE")?getenv("PS1_CAPTURE"):"";
    FILE *csv=getenv("PS1_FRAMES_CSV")?fopen(getenv("PS1_FRAMES_CSV"),"w"):NULL;
    if(csv) fprintf(csv,"frame,ms,gpu_cmd_ms,gpu_scan_ms,width,height\n");
    double *spent=calloc(total,sizeof(double)), *gcmd=calloc(total,sizeof(double)), *gscan=calloc(total,sizeof(double));
    uint64_t stereo_from=0, serial_from=0;
    double wall0=0;
    for(int i=0;i<total;i++) {
        if(i==from) { stereo_from=stereo; serial_from=ps_video_serial(); wall0=now_ms(); }
        unsigned mask=0;
        for(int j=5;j<argc;j++) {
            unsigned a,b,m;
            if(sscanf(argv[j],"%u:%u:%x",&a,&b,&m)!=3) return 2;
            if(i>=a && i<=b)mask|=m;
        }
        if(drive && i>=8050) mask |= ps_test_steer(i);
        gpu_cmd=gpu_scan=0;
        double t0=now_ms();
        if(!ps_frame(mask)) {fprintf(stderr,"frame %d: %s\n",i,ps_error());return 1;}
        spent[i]=now_ms()-t0; gcmd[i]=gpu_cmd; gscan[i]=gpu_scan;
        if(csv) fprintf(csv,"%d,%.4f,%.4f,%.4f,%u,%u\n",i,spent[i],gcmd[i],gscan[i],ps_width(),ps_height());
        char key[16]; snprintf(key,sizeof(key),"%d",i+1);
        const char *p=capture; size_t kn=strlen(key);
        while((p=strstr(p,key))) {
            if((p==capture||p[-1]==',') && (p[kn]==','||!p[kn])) {
                char path[4096]; snprintf(path,sizeof(path),"%s/frame-%05d.png",outdir,i+1);
                if(!write_png(path)) fprintf(stderr,"capture %d failed\n",i+1);
                break;
            }
            p+=kn;
        }
    }
    double wall=now_ms()-wall0;
    int n=total-from; if(n<=0) return 0;
    double sum=0,sumc=0,sums=0;
    for(int i=from;i<total;i++) {sum+=spent[i];sumc+=gcmd[i];sums+=gscan[i];}
    qsort(spent+from,n,sizeof(double),cmp);
    double guest_s=n/ps_fps();
    printf("BENCH frames=%d window=%d..%d enhance=%d size=%ux%u fps_target=%.3f\n",total,from,total,enhance,ps_width(),ps_height(),ps_fps());
    printf("BENCH guest_fps=%.1f mean_ms=%.3f p50_ms=%.3f p95_ms=%.3f p99_ms=%.3f max_ms=%.3f\n",n/(wall/1e3),sum/n,spent[from+n/2],spent[from+n*95/100],spent[from+n*99/100],spent[total-1]);
    printf("BENCH gpu_cmd_ms=%.3f gpu_scan_ms=%.3f rest_ms=%.3f gpu_share=%.1f%%\n",sumc/n,sums/n,(sum-sumc-sums)/n,100*(sumc+sums)/sum);
    printf("BENCH audio_frames_per_guest_s=%.1f nonzero_samples=%" PRIu64 " unique_video_frames=%" PRIu64 " skipped=%u\n",(stereo-stereo_from)/guest_s,nonzero,ps_video_serial()-serial_from,ps_skipped_frames());
    if(csv) fclose(csv);
    ps_end();
    return 0;
}

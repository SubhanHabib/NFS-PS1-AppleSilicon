// Headless verification using the same pad, disc, pixels and audio as the app.
// argv: module cue private-dir frames capture-every [first:last:mask ...]
#include "Player.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <inttypes.h>
#include <time.h>
static double *spent;
static int cmp(const void *a,const void *b){double x=*(const double*)a,y=*(const double*)b;return x<y?-1:x>y;}
static uint64_t audible,frames;
static int peak;
extern uint16_t ps_test_steer(unsigned frame);
static FILE *audioFile;
static int frameIndex;

static void audio(const int16_t *p,size_t n) {
    frames+=n;
    if(audioFile && ((frameIndex>=2000 && frameIndex<2180) || (frameIndex>=9000 && frameIndex<9180))) {
        if(fwrite(p,4,n,audioFile)!=n) exit(2);
    }

    for(size_t i=0;i<2*n;i++) { int a=abs(p[i]); audible+=a!=0; if(a>peak)peak=a; }
}
int main(int argc,char **argv) {
    if(argc<6) return 2;
    if(!ps_start(argv[1],argv[2],argv[3],audio)) {fprintf(stderr,"%s\n",ps_error());return 1;}
    int total=atoi(argv[4]),every=atoi(argv[5]);
    int drive=getenv("PS1_DRIVE") && !strcmp(argv[1],"high-stakes");
    int stick=0,stickFrom=0; // PS1_STICK=first frame:left stick x
    if(getenv("PS1_STICK") && sscanf(getenv("PS1_STICK"),"%d:%d",&stickFrom,&stick)!=2) return 2;
    // PS1_SCALE=1..4, or PS1_ENHANCE=1 for 2x. PS1_SCALE_AT=frame:scale changes it during the run.
    int scaleAt=-1,scaleTo=0;
    if(getenv("PS1_SCALE_AT") && sscanf(getenv("PS1_SCALE_AT"),"%d:%d",&scaleAt,&scaleTo)!=2) return 2;
    if(getenv("PS1_SCALE")) ps_set_render_scale(atoi(getenv("PS1_SCALE")));
    else if(getenv("PS1_ENHANCE")) ps_set_render_scale(atoi(getenv("PS1_ENHANCE"))?2:1);
    const char *record=getenv("PS1_PCM");
    if(record && !(audioFile=fopen(record,"wb"))) return 2;
    spent=calloc(total,sizeof(double));
    int from=getenv("PS1_TIME_FROM")?atoi(getenv("PS1_TIME_FROM")):0;
    for(int i=0;i<total;i++) {
        frameIndex=i;
        if(i==scaleAt) ps_set_render_scale(scaleTo);
        struct timespec t0,t1; clock_gettime(CLOCK_MONOTONIC_RAW,&t0);
        unsigned mask=0;
        for(int j=6;j<argc;j++) {
            unsigned a,b,m;
            if(sscanf(argv[j],"%u:%u:%x",&a,&b,&m)!=3) return 2;
            if(i>=a && i<=b)mask|=m;
        }
        if(drive && i>=8050) mask |= ps_test_steer(i);
        if(stick && i>=stickFrom) ps_set_sticks(stick,0,0,0);
        if(!ps_frame(mask)) {fprintf(stderr,"frame %d: %s\n",i,ps_error());return 1;}
        clock_gettime(CLOCK_MONOTONIC_RAW,&t1);
        spent[i]=(t1.tv_sec-t0.tv_sec)*1e3+(t1.tv_nsec-t0.tv_nsec)/1e6;
        if((i+1==total || (every && (i+1)%every==0)) && ps_width()) {
            char path[4096]; snprintf(path,sizeof(path),"%s/frame-%05d.ppm",argv[3],i+1);
            FILE *f=fopen(path,"wb"); if(!f)return 2;
            fprintf(f,"P6\n%u %u\n255\n",ps_width(),ps_height());
            for(unsigned j=0;j<ps_width()*ps_height();j++) {
                uint32_t c=ps_pixels()[j]; unsigned char p[]={c>>16,c>>8,c}; fwrite(p,1,3,f);
            }
            fclose(f);
        }
    }
    printf("%d frames | %ux%u | %"PRIu64" stereo frames | %"PRIu64" nonzero samples | peak %d\n",total,ps_width(),ps_height(),frames,audible,peak);
    if(from<total) {
        int n=total-from; double sum=0; for(int i=from;i<total;i++) sum+=spent[i];
        qsort(spent+from,n,sizeof(double),cmp);
        printf("frame time %d..%d: mean %.3f ms | p50 %.3f | p95 %.3f | p99 %.3f | max %.3f\n",from,total,sum/n,spent[from+n/2],spent[from+n*95/100],spent[from+n*99/100],spent[total-1]);
    }
    if(audioFile) fclose(audioFile);
    ps_end();
}

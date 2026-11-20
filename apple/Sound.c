#include <AudioToolbox/AudioToolbox.h>
#include <pthread.h>
#include <stdio.h>
#include <stdint.h>
#include <string.h>
#include "Player.h"
static AudioQueueRef queue;
static pthread_mutex_t lock=PTHREAD_MUTEX_INITIALIZER;
enum { capacity=16384, chunk=1024 };
static int16_t ring[capacity*2];
static unsigned readAt,writeAt,available;
#if TARGET_OS_SIMULATOR
// Record a fixed number of samples from the actual output queue in simulator acceptance runs.
static FILE *capture;
static unsigned remaining;
void ps_test_audio(const char *path) {
    pthread_mutex_lock(&lock);
    if(capture) fclose(capture);
    capture=fopen(path,"wb"); remaining=44100*2;
    pthread_mutex_unlock(&lock);
}
#endif
static void drain(void *ctx,AudioQueueRef q,AudioQueueBufferRef b) {
    int16_t *out=b->mAudioData;
    pthread_mutex_lock(&lock);
    unsigned n=available<chunk?available:chunk;
    for(unsigned i=0;i<n;i++,readAt=(readAt+1)%capacity) memcpy(out+2*i,ring+readAt*2,4);
    available-=n;
    memset(out+2*n,0,(chunk-n)*4);
#if TARGET_OS_SIMULATOR
    if(capture) {
        unsigned count=remaining<chunk?remaining:chunk;
        fwrite(out,4,count,capture); remaining-=count;
        if(!remaining) {fclose(capture);capture=NULL;}
    }
#endif
    pthread_mutex_unlock(&lock);
    b->mAudioDataByteSize=chunk*4; AudioQueueEnqueueBuffer(q,b,0,NULL);
}
void ps_audio_feed(const int16_t *in,size_t n) {
    if(!queue) return;
    pthread_mutex_lock(&lock);
    for(size_t i=0;i<n;i++,writeAt=(writeAt+1)%capacity) {
        if(available==capacity) readAt=(readAt+1)%capacity; else ++available;
        memcpy(ring+writeAt*2,in+i*2,4);
    }
    pthread_mutex_unlock(&lock);
}
void ps_audio_start(void) {
    if(queue)return;
    AudioStreamBasicDescription d={44100,kAudioFormatLinearPCM,kAudioFormatFlagIsSignedInteger|kAudioFormatFlagIsPacked,4,1,4,2,16,0};
    if(AudioQueueNewOutput(&d,drain,NULL,NULL,NULL,0,&queue)) {queue=NULL;return;}
    readAt=writeAt=available=0;
    for(int i=0;i<3;i++) {
        AudioQueueBufferRef b;
        if(AudioQueueAllocateBuffer(queue,chunk*4,&b)) {ps_audio_stop();return;}
        drain(NULL,queue,b);
    }
    if(AudioQueueStart(queue,NULL))ps_audio_stop();
}
void ps_audio_stop(void) {
#if TARGET_OS_SIMULATOR
    pthread_mutex_lock(&lock);
    if(capture){fclose(capture);capture=NULL;}
    pthread_mutex_unlock(&lock);
#endif
    if(queue){ AudioQueueStop(queue,true); AudioQueueDispose(queue,true); queue=NULL; }
}

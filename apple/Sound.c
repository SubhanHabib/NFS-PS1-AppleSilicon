// Audio output for the PS1 core.
//
// The core makes 44.1 kHz stereo in one burst per video frame (~735 frames).
// The game loop and the audio hardware run on different clocks, so the ring
// slowly fills or drains. Rate control keeps it near a target level:
// playback speed moves by at most 0.5%, which nobody can hear.
// Cubic interpolation reads the ring at that speed.
// Before play starts (and after any gap) the ring is pre-filled, and gaps
// fade out and back in instead of jumping to zero, so they do not click.
#include <AudioToolbox/AudioToolbox.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
#include "Player.h"

enum { capacity = 16384, mask = capacity - 1 };
enum { chunk = 512, legacyChunk = 1024, fadeLength = 96 };
enum { target = 1800 };          // ~41 ms in the ring, plus 3 x 512 queued
static const double maxDelta = 0.005;

static AudioQueueRef queue;
static int16_t ring[capacity * 2];
static _Atomic uint32_t written, released;   // producer / consumer counters
static uint32_t readAt;                      // consumer only: index of s0
static double phase;                         // fraction between s0 and s1
static double level = target;                // smoothed ring level
static double ratio = 1;
static int priming = 1, fadeIn, legacy, paused;
static float lastL, lastR;
static _Atomic uint64_t fedTotal, playedTotal, dropped, underruns, gapFrames;
static _Atomic int levelNow;
static _Atomic double ratioNow = 1;

#if TARGET_OS_SIMULATOR
// Record a fixed number of samples from the actual output queue in simulator acceptance runs.
#include <pthread.h>
static pthread_mutex_t captureLock = PTHREAD_MUTEX_INITIALIZER;
static FILE *capture;
static unsigned remaining;
void ps_test_audio(const char *path) {
    pthread_mutex_lock(&captureLock);
    if (capture) fclose(capture);
    capture = fopen(path, "wb"); remaining = 44100 * 2;
    pthread_mutex_unlock(&captureLock);
}
#endif

static inline float sampleAt(uint32_t index, int channel) {
    return ring[(index & mask) * 2 + channel];
}
static inline float cubic(float a, float b, float c, float d, float t) {
    // Catmull-Rom: passes through b and c, smooth at both ends.
    return b + 0.5f * t * (c - a + t * (2 * a - 5 * b + 4 * c - d + t * (3 * (b - c) + d - a)));
}
static inline int16_t clamp16(float v) {
    return v > 32767 ? 32767 : v < -32768 ? -32768 : (int16_t)lrintf(v);
}

static unsigned render(int16_t *out, unsigned frames) {
    uint32_t w = atomic_load_explicit(&written, memory_order_acquire);
    uint32_t avail = w - readAt;
    atomic_store_explicit(&levelNow, (int)avail, memory_order_relaxed);
    if (legacy) {
        // Build 5 behaviour, kept for A/B: copy what is there, zero the rest.
        unsigned n = avail < frames ? avail : frames;
        for (unsigned i = 0; i < n; i++, readAt++) memcpy(out + 2 * i, ring + (readAt & mask) * 2, 4);
        memset(out + 2 * n, 0, (frames - n) * 4);
        if (n < frames) atomic_fetch_add(&underruns, 1);
        atomic_store_explicit(&released, readAt, memory_order_release);
        return n;
    }
    if (!priming && avail > 4 * target) {
        // Far too much queued (e.g. after a burst). Restart near the target so sound is not late.
        priming = 1;
    }
    if (priming) {
        if (avail < target) {
            memset(out, 0, frames * 4);
            atomic_fetch_add(&gapFrames, frames);
            return 0;
        }
        // Start from a fresh ring position. Skip anything beyond the target.
        readAt = w - target + 1; phase = 0; level = target; ratio = 1;
        priming = 0; fadeIn = fadeLength;
        avail = w - readAt;
    }
    level += (avail - level) * ((double)frames / 44100 / 0.6);
    double error = (level - (double)target) / (double)target;
    if (error > 1) error = 1; else if (error < -1) error = -1;
    ratio = 1 + maxDelta * error;
    atomic_store_explicit(&ratioNow, ratio, memory_order_relaxed);
    unsigned made = 0;
    for (; made < frames; made++) {
        // Need s-1, s0, s1, s2 in the ring.
        if (w - readAt < 3) break;
        float t = (float)phase, l, r;
        l = cubic(sampleAt(readAt - 1, 0), sampleAt(readAt, 0), sampleAt(readAt + 1, 0), sampleAt(readAt + 2, 0), t);
        r = cubic(sampleAt(readAt - 1, 1), sampleAt(readAt, 1), sampleAt(readAt + 1, 1), sampleAt(readAt + 2, 1), t);
        if (fadeIn) { float g = 1 - (float)fadeIn / fadeLength; l *= g; r *= g; fadeIn--; }
        out[2 * made] = clamp16(l); out[2 * made + 1] = clamp16(r);
        lastL = l; lastR = r;
        phase += ratio;
        unsigned step = (unsigned)phase; readAt += step; phase -= step;
    }
    if (made < frames) {
        // Ran dry. Fade from the last sample instead of jumping to zero.
        atomic_fetch_add(&underruns, 1);
        for (unsigned i = made; i < frames; i++) {
            unsigned k = i - made;
            float g = k < fadeLength ? 1 - (float)k / fadeLength : 0;
            out[2 * i] = clamp16(lastL * g); out[2 * i + 1] = clamp16(lastR * g);
        }
        atomic_fetch_add(&gapFrames, frames - made);
        lastL = lastR = 0;
        priming = 1;
    }
    // Keep s-1 alive for the next callback.
    atomic_store_explicit(&released, readAt - 1, memory_order_release);
    return made;
}

static void drain(void *ctx, AudioQueueRef q, AudioQueueBufferRef b) {
    (void)ctx;
    unsigned frames = b->mAudioDataBytesCapacity / 4;
    int16_t *out = b->mAudioData;
    if (paused) memset(out, 0, frames * 4);
    else atomic_fetch_add(&playedTotal, render(out, frames));
#if TARGET_OS_SIMULATOR
    pthread_mutex_lock(&captureLock);
    if (capture) {
        unsigned count = remaining < frames ? remaining : frames;
        fwrite(out, 4, count, capture); remaining -= count;
        if (!remaining) { fclose(capture); capture = NULL; }
    }
    pthread_mutex_unlock(&captureLock);
#endif
    b->mAudioDataByteSize = frames * 4;
    AudioQueueEnqueueBuffer(q, b, 0, NULL);
}

void ps_audio_feed(const int16_t *in, size_t n) {
    if (!queue) return;
    uint32_t w = atomic_load_explicit(&written, memory_order_relaxed);
    uint32_t r = atomic_load_explicit(&released, memory_order_acquire);
    uint32_t space = capacity - 4 - (w - r);
    if (n > space) { atomic_fetch_add(&dropped, n - space); n = space; }
    for (size_t i = 0; i < n; i++, w++) memcpy(ring + (w & mask) * 2, in + i * 2, 4);
    atomic_store_explicit(&written, w, memory_order_release);
    atomic_fetch_add(&fedTotal, n);
}

int ps_audio_level(void) {
    return atomic_load_explicit(&levelNow, memory_order_relaxed);
}

void ps_audio_stats(PSAudioStats *s) {
    s->fed = atomic_load(&fedTotal);
    s->played = atomic_load(&playedTotal);
    s->dropped = atomic_load(&dropped);
    s->underruns = atomic_load(&underruns);
    s->gapFrames = atomic_load(&gapFrames);
    s->level = ps_audio_level();
    s->ratio = atomic_load(&ratioNow);
}

void ps_audio_pause(int pause) {
    if (!queue || paused == !!pause) return;
    paused = !!pause;
    if (paused) AudioQueuePause(queue);
    else {
        // Start clean after the pause. Old audio would play late.
        priming = 1;
        AudioQueueStart(queue, NULL);
    }
}

// After an interruption (call, Siri, alarm) the system stops the queue.
// Start it again and re-fill before playing, so old sound is not played late.
void ps_audio_restart(void) {
    if (!queue || paused) return;
    priming = 1;
    AudioQueueStart(queue, NULL);
}

void ps_audio_start(void) {
    if (queue) return;
    const char *mode = getenv("PS1_LEGACY_AUDIO");
    legacy = mode && *mode == '1';
    AudioStreamBasicDescription d = {44100, kAudioFormatLinearPCM,
        kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked, 4, 1, 4, 2, 16, 0};
    if (AudioQueueNewOutput(&d, drain, NULL, NULL, NULL, 0, &queue)) { queue = NULL; return; }
    atomic_store(&written, 0); atomic_store(&released, 0);
    atomic_store(&fedTotal, 0); atomic_store(&playedTotal, 0); atomic_store(&dropped, 0);
    atomic_store(&underruns, 0); atomic_store(&gapFrames, 0);
    readAt = 1; phase = 0; level = target; ratio = 1; priming = 1; paused = 0; fadeIn = 0;
    atomic_store(&released, 0); atomic_store(&written, 1);   // s-1 is a silent frame
    memset(ring, 0, sizeof ring);
    unsigned frames = legacy ? legacyChunk : chunk;
    for (int i = 0; i < 3; i++) {
        AudioQueueBufferRef b;
        if (AudioQueueAllocateBuffer(queue, frames * 4, &b)) { ps_audio_stop(); return; }
        drain(NULL, queue, b);
    }
    const char *mute = getenv("PS1_BENCH_MUTE");   // silent test runs; the queue still runs and is measured
    if (mute && *mute == '1') AudioQueueSetParameter(queue, kAudioQueueParam_Volume, 0);
    if (AudioQueueStart(queue, NULL)) ps_audio_stop();
}

void ps_audio_stop(void) {
#if TARGET_OS_SIMULATOR
    pthread_mutex_lock(&captureLock);
    if (capture) { fclose(capture); capture = NULL; }
    pthread_mutex_unlock(&captureLock);
#endif
    if (queue) { AudioQueueStop(queue, true); AudioQueueDispose(queue, true); queue = NULL; }
}

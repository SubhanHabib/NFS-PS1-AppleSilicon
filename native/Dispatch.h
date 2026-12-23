#pragma once
#include <stdint.h>
struct psxRegisters;
typedef void (*NativeOp)(struct psxRegisters *);
typedef struct { uint32_t physical, routine, overlay; } Site;
typedef struct {
    const char *id;
    const Site *sites;
    unsigned count;
    // 16 bits per routine. They tell apart the routines that share an
    // address (overlays) but cannot give back the instruction word.
    const uint16_t *checks;
    const NativeOp *routines;
    uint32_t seed;
    const char *const *layers; // names for Site.overlay, for the error message
} Module;
// tools/lift.py word_check() must match. The generator picks the seed so that
// no two words that share a dispatch slot have the same check.
static inline unsigned ps_word_check(unsigned word,unsigned seed) {
    return (word*(0x9e3779b1u+2u*seed))>>16;
}
extern const Module *const modules[];
extern const unsigned moduleCount;
void ps_dispatch(struct psxRegisters *,unsigned pc,unsigned word);

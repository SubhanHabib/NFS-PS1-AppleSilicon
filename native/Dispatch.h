#pragma once
#include <stdint.h>
struct psxRegisters;
typedef void (*NativeOp)(struct psxRegisters *);
typedef struct { uint32_t physical, routine, overlay; } Site;
typedef struct {
    const char *id;
    const Site *sites;
    unsigned count;
    const uint32_t *signatures;
    const NativeOp *routines;
} Module;
extern const Module *const modules[];
extern const unsigned moduleCount;
void ps_dispatch(struct psxRegisters *,unsigned pc,unsigned word);
void ps_delay_fault(unsigned pc,unsigned word);

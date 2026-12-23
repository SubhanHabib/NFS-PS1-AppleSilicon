"""Configure pinned console services for PC-indexed ahead-of-time native routines."""
import re
from pathlib import Path
from reference import original, no_debug_syscall


def between(text, start, end, replacement):
    a=text.index(start)
    b=text.index(end,a+len(start))
    return text[:a]+replacement+text[b:]


def configure(core):
    file='libpcsxcore/psxinterpreter.c'
    src=original(core,file)
    src=between(src,'// Subsets','// load delay','#include "Dispatch.h"\n')
    # The Need for Speed has hand-written GTE code with a jump in a branch's delay slot.
    # The core works out where such a pair goes; the one instruction it then runs is native.
    src=src.replace('psxBSC[code >> 26](regs, code);\n\t\t\tregs->pc = tar2;','ps_dispatch(regs,tar1,code);\n\t\t\tregs->pc = tar2;')
    src=src.replace('\t\tlog_unhandled("branch in DS: %08x->%08x\\n", pc, regs->pc);\n','')
    assert src.count('ps_dispatch(regs,tar1,')==1 and 'branch in DS' not in src
    src=src.replace('psxBSC[code >> 26](regs, code);','ps_dispatch(regs,pc,code);')
    src=src.replace('psxBSC[regs->code >> 26](regs, regs->code);','ps_dispatch(regs,pc,regs->code);')
    src=between(src,'OP(psxSPECIAL)','OP(psxCOP0)','')
    src=between(src,'static void (INT_ATTR *psxBSC[64])','static int intInit()', '')
    src=between(src,'static void setupCop(u32 sr)\n{','\t// the dynarec',
                'static void setupCop(u32 sr) { (void)sr; }\nvoid intApplyConfig(void) {\n\tint cycle_mult;\n')
    assert 'psxBSC' not in src and 'psxSPC' not in src
    assert src.count('ps_dispatch(regs,pc,')==3
    # The private generated C calls the opcode body with a compile-time constant.
    # Keep the memory, IRQ and branch scheduler shared across translation units.
    header=src[:src.index('static int intInit()')]
    header=between(header,'u32 intFakeFetch(u32 pc)','static u32 INT_ATTR fetchNoCache','')
    header=between(header,'static u32 INT_ATTR fetchNoCache','/**** R3000A Instruction Macros','')
    header=between(header,'// tar1 is main branch','static void doBranchReg(',
                   'void ps_native_branch(psxRegisters *,u32,enum R3000Abdt);\n#define doBranch ps_native_branch\n')
    header=between(header,'static inline void execI_(', 'OP(psxRFE)',
                   'void ps_native_swints(psxRegisters *,int);\n#define psxTestSWInts ps_native_swints\n')
    header=between(header,'static void setupCop(u32 sr);','OP(psxMTC0)','')
    header=header.replace('static void intException(psxRegisters','static void intException(psxRegisters')
    (core/'libpcsxcore/native_semantics.h').write_text(header)
    src=src.replace('static void doBranch(psxRegisters','void ps_native_branch(psxRegisters').replace('doBranch(regs','ps_native_branch(regs')
    src=src.replace('static inline void psxTestSWInts','void ps_native_swints').replace('psxTestSWInts(regs','ps_native_swints(regs')
    (core/file).write_text(src)
    no_debug_syscall(core)
    # Closed player format support; the importer determines the CUE, never a sibling by guessing.
    # Avoid executable mappings for guest RAM or the software rasterizer.
    for rel in ['libpcsxcore/psxmem.c','frontend/libretro.c']:
        path=core/rel
        text=path.read_text()
        if rel.endswith('psxmem.c'): text=original(core,rel)
        text=text.replace('PROT_READ | PROT_WRITE | PROT_EXEC','PROT_READ | PROT_WRITE')
        path.write_text(text)

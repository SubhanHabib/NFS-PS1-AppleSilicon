"""Build the development-only reference recorder. It is never linked into an app."""
from pathlib import Path
import os, sys, subprocess
from homebrew import external, ROOT
CORE_PIN = "7b0e8f8fadfbce3d170d195b9d9eecaabfa08c8e"


def checkout(path):
    if not (path/'.git').exists():
        path.parent.mkdir(parents=True, exist_ok=True)
        subprocess.run(['git','clone','-q','https://github.com/libretro/pcsx_rearmed',path],check=True)
        subprocess.run(['git','-C',path,'checkout','-q',CORE_PIN],check=True)
    actual = subprocess.check_output(['git','-C',path,'rev-parse','HEAD'],text=True).strip()
    if actual!=CORE_PIN:
        raise ValueError('Incorrect PCSX-ReARMed revision')


def original(core, file):
    return subprocess.check_output(['git','-C',core,'show',f'{CORE_PIN}:{file}']).decode()


def no_debug_syscall(core):
    file = 'frontend/libretro.c'
    text = original(core,file)
    start = text.index('#if defined(__MACH__)',text.index('void retro_init(void)'))
    end = text.index('#endif',start)+len('#endif')
    (core/file).write_text(text[:start]+text[end:])


def build(work):
    core=work/'reference-core'
    checkout(core)
    no_debug_syscall(core)
    file='libpcsxcore/psxinterpreter.c'
    text=original(core,file)
    # Only system stubs and code copied/altered by the game need a trace.
    # Cache the last word per location so the reference log remains compact.
    log='''
#include <stdio.h>
static void record_site(u32 pc,u32 code) {
    static u32 words[1<<20]; static unsigned char seen[1<<20]; static FILE *out;
    u32 key=(pc>>2) & ((1<<20)-1);
    if(seen[key] && words[key]==code) return;
    words[key]=code; seen[key]=1;
    if(!out) { const char *p=getenv("PS_TRACE"); if(!p) return; out=fopen(p,"wb"); if(!out) abort(); }
    fwrite(&pc,4,1,out); fwrite(&code,4,1,out);
}
'''
    text=text.replace('// Subsets',log+'\n// Subsets')
    text=text.replace('psxBSC[regs->code >> 26](regs, regs->code);','record_site(pc,regs->code); psxBSC[regs->code >> 26](regs, regs->code);')
    text=text.replace('psxBSC[code >> 26](regs, code);','record_site(regs->pc-4,code); psxBSC[code >> 26](regs, code);')
    (core/file).write_text(text)
    subprocess.run(['make','-s','-f','Makefile.libretro','-j'+os.environ.get('PS1_JOBS','8'),'platform=osx','HAVE_CHD=0','DYNAREC=0','STATIC_LINKING=1','TARGET=reference.a'],cwd=core,check=True)
    subprocess.run(['xcrun','clang','-O2','-DPS_REFERENCE','-DPS1_ACCEPTANCE','-Inative','-I'+str(core/'deps/libretro-common/include'),ROOT/'native/Player.c',ROOT/'tests/runner.c',ROOT/'tests/SimulatorDrive.c',core/'reference.a','-lz','-o',work/'reference'],cwd=ROOT,check=True)


if __name__=='__main__': build(external(sys.argv[1]))

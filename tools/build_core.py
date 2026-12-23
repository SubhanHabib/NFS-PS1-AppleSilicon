import argparse, concurrent.futures, os, subprocess, sys
from pathlib import Path
from homebrew import ROOT, external, TITLES, master
from reference import checkout
from native_core import configure
import metal_core
from lift import lift, lift_static, add_traces, ops, write_module
from iso import Disc
from retail import RETAIL

TRIPLES={'macosx':'arm64-apple-macos13','iphonesimulator':'arm64-apple-ios16-simulator','iphoneos':'arm64-apple-ios16','appletvsimulator':'arm64-apple-tvos27.1-simulator','appletvos':'arm64-apple-tvos27.1'}
def run(args,**kw): subprocess.run(list(map(str,args)),check=True,**kw)

def flags(sdk):
    sysroot=subprocess.check_output(['xcrun','--sdk',sdk,'--show-sdk-path'],text=True).strip()
    return ['-target',TRIPLES[sdk],'-isysroot',sysroot]

def prepare(work,discs,titles):
    core=work/'reference-core'
    checkout(core)
    boots={}
    for folder in discs: boots[Disc(folder).boot().upper()]=folder
    for slug in [t for t in titles if t in RETAIL]:
        folder=boots.get(RETAIL[slug]['boot'])
        if not folder: raise ValueError(f"{slug} needs the disc that boots {RETAIL[slug]['boot']}")
        sites=lift_static(slug,Disc(folder))
        add_traces(sites,(work/'trace'/slug).glob('sites*'))
        write_module(work/'translated'/slug,slug,sites,ops(core))
    titles=[t for t in titles if t not in RETAIL]
    if not titles: return
    media=boots.get('SLUS_008.26')
    project=work/'research/high-stakes'
    pin='ae8517ac3504aec781b6d55539e2cac046ad0b6c'
    if not project.exists():
        run(['git','clone','-q','--no-checkout','https://github.com/mayhemdotcpp/nfs4-recomp',project])
        run(['git','-C',project,'checkout','-q',pin])
    if subprocess.check_output(['git','-C',project,'rev-parse','HEAD'],text=True).strip()!=pin: raise ValueError('High Stakes map revision mismatch')
    for slug in titles:
        sites=lift(work,core,media,slug,project)
        write_module(work/'translated'/slug,slug,sites,ops(core))

def build(work,sdk,titles,jobs):
    dest=work/sdk
    core=dest/'core-arm64'
    dest.mkdir(exist_ok=True)
    if not (core/'.git').exists():
        checkout(work/'reference-core')
        run(['git','clone','-q','--local',work/'reference-core',core])
    checkout(core)
    configure(core)
    metal_core.configure(core)
    target=flags(sdk)
    compiler=subprocess.check_output(['xcrun','--find','clang'],text=True).strip()
    run(['make','-s','-f','Makefile.libretro',f'-j{jobs}','platform=osx','DYNAREC=0','HAVE_CHD=0','STATIC_LINKING=1','TARGET=hardware.a','CC='+compiler,'ARCHFLAGS='+' '.join(target),'ARCH=arm64','BUILTIN_GPU=neon','CPPFLAGS=-I'+str(ROOT/'native')],cwd=core)
    inc=['-I'+str(core/'plugins/gpulib'),'-I'+str(core/'libpcsxcore'),'-I'+str(core/'include'),'-I'+str(ROOT/'native'),'-I'+str(core/'deps/libretro-common/include')]
    # Compile each private C translation once to Apple ARM64 assembly. Its C ABI and
    # layout are identical on the three arm64 targets. The assembler stamps the platform.
    asm=work/'arm64-asm'; asm.mkdir(exist_ok=True)
    objects=dest/'objects'; objects.mkdir(exist_ok=True)
    def compile_one(pair):
        slug,src=pair
        name=slug+'_'+src.stem
        obj=objects/(name+'.o')
        if src.name=='map.c':
            run(['xcrun','clang',*target,*inc,os.environ.get('PS1_OPT','-O2'),'-c',src,'-o',obj])
        else:
            code=asm/(name+'.s')
            if not code.exists() or code.stat().st_mtime < max(src.stat().st_mtime,Path(__file__).stat().st_mtime,(ROOT/'tools/native_core.py').stat().st_mtime):
                run(['xcrun','clang',*flags('macosx'),*inc,'-DHAVE_LIBRETRO','-DDRC_DISABLE','-DNDEBUG',os.environ.get('PS1_OPT','-O2'),'-S',src,'-o',code])
                # Emit generic CPU text. Mach-O load commands come from the final target.
                code.write_text('\n'.join(line for line in code.read_text().splitlines() if '.build_version' not in line and '.subsections_via_symbols' not in line)+'\n')
            run(['xcrun','clang',*target,'-c',code,'-o',obj])
        return obj
    tasks=[(s,p) for s in titles for p in sorted((work/'translated'/s).glob('*.c'))]
    with concurrent.futures.ThreadPoolExecutor(jobs) as pool: files=list(pool.map(compile_one,tasks))
    names=['ps_'+s.replace('-','_')+'_module' for s in titles]
    registry=dest/'registry.c'
    registry.write_text('#include "Dispatch.h"\n'+'\n'.join('extern const Module '+n+';' for n in names)+'\nconst Module *const modules[]={'+','.join('&'+n for n in names)+',0};\nconst unsigned moduleCount='+str(len(names))+';\n')
    for src in [registry,ROOT/'native/Player.c',ROOT/'native/Dispatch.c']:
        obj=objects/(src.stem+'.o'); run(['xcrun','clang',*target,*inc,'-O2','-c',src,'-o',obj]); files.append(obj)
    # Metal drawing backend (native/GPUSwitch.c picks it or NEON when the GPU starts).
    obj=objects/'GPUSwitch.o'; run(['xcrun','clang',*target,*inc,'-O2','-c',ROOT/'native/GPUSwitch.c','-o',obj]); files.append(obj)
    obj=objects/'MetalGPU.o'; run(['xcrun','clang',*target,*inc,'-I'+str(core/'frontend'),'-O2','-fobjc-arc','-c',ROOT/'native/MetalGPU.m','-o',obj]); files.append(obj)
    run(['xcrun','libtool','-static','-o',dest/'libPS1.a',core/'hardware.a',*files])
    (dest/'modules.json').write_text(__import__('json').dumps(titles))
    if sdk=='macosx': run(['xcrun','clang',*target,*inc,'-O2','-DPS1_ACCEPTANCE',ROOT/'tests/runner.c',ROOT/'tests/SimulatorDrive.c',dest/'libPS1.a','-lz','-framework','Metal','-framework','Foundation','-o',dest/'runner'])

if __name__=='__main__':
    parser=argparse.ArgumentParser(); parser.add_argument('private'); parser.add_argument('--disc',type=Path,action='append',default=[],help='retail disc folder; repeat for each game')
    parser.add_argument('--prepare',action='store_true'); parser.add_argument('--sdk',choices=TRIPLES); parser.add_argument('--jobs',type=int,default=8)
    parser.add_argument('--titles',default=','.join(['high-stakes',*RETAIL,'vector-run','signal-grid'])); args=parser.parse_args()
    work=external(args.private); titles=[s for s in args.titles.split(',') if s]
    if args.prepare: prepare(work,args.disc,titles)
    if args.sdk: build(work,args.sdk,titles,args.jobs)

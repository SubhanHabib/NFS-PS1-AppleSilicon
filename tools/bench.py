"""Headless Mac performance run of the recorded High Stakes race drive.

Links tests/bench.c against the private macOS libPS1.a, replays the record.py race
inputs with original pixels and with the 2x software render, and writes a summary,
a per-frame CSV and PNG frames for each mode under PRIVATE/bench/LABEL.
"""
import argparse, json, os, shutil, subprocess
from pathlib import Path
from homebrew import ROOT, external
from build_core import flags
from record import TEST_DRIVE

def link(work):
    core=work/'macosx/core-arm64'
    inc=[f'-I{p}' for p in (core/'plugins/gpulib',core/'libpcsxcore',core/'include',ROOT/'native',core/'deps/libretro-common/include')]
    exe=work/'macosx/bench'
    subprocess.run(['xcrun','clang',*flags('macosx'),*inc,'-O2','-DPS1_ACCEPTANCE',ROOT/'tests/bench.c',ROOT/'tests/SimulatorDrive.c',work/'macosx/libPS1.a','-lz','-framework','Metal','-framework','Foundation','-o',exe],check=True)
    return exe

def bench(exe,cue,out,frames,window,captures,enhance):
    if out.exists(): shutil.rmtree(out)
    save=out/'save'; save.mkdir(parents=True)
    env=dict(os.environ,PS1_ENHANCE=str(int(enhance)),PS1_TIME_FROM=str(window),PS1_OUT=str(out),
             PS1_CAPTURE=','.join(map(str,captures)),PS1_FRAMES_CSV=str(out/'frames.csv'))
    env.pop('PS1_DRIVE',None)
    run=subprocess.run(['nice','-n',os.environ.get('PS1_NICE','15'),exe,'high-stakes',cue,save,str(frames),*TEST_DRIVE.split()],env=env,check=True,capture_output=True,text=True)
    result={}
    for line in run.stdout.splitlines():
        if line.startswith('BENCH '):
            for field in line.split()[1:]:
                key,value=field.split('=',1)
                try: result[key]=float(value.rstrip('%'))
                except ValueError: result[key]=value
    (out/'summary.json').write_text(json.dumps(result,indent=1)+'\n')
    return result

if __name__=='__main__':
    p=argparse.ArgumentParser(); p.add_argument('private'); p.add_argument('disc',type=Path)
    p.add_argument('--label',default='software-gpu'); p.add_argument('--frames',type=int,default=16000)
    p.add_argument('--window',type=int,default=3600,help='first frame of the timed race window')
    p.add_argument('--capture',default='3000,6000,9000,12000'); p.add_argument('--modes',default='off,2x')
    a=p.parse_args(); work=external(a.private)
    cues=[c for c in a.disc.glob('*.cue') if not c.name.startswith('._')] if a.disc.is_dir() else [a.disc]
    if len(cues)!=1: raise ValueError('One retail CUE is required')
    exe=link(work); root=work/'bench'/a.label; results={}
    for mode in a.modes.split(','):
        results[mode]=bench(exe,cues[0],root/mode,a.frames,a.window,[int(c) for c in a.capture.split(',')],mode=='2x')
        print(mode,json.dumps(results[mode]),flush=True)
    (root/'summary.json').write_text(json.dumps(results,indent=1)+'\n')
